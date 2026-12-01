# Factory: Business Architecture

**Status:** Accepted · **Version:** 1.0 · **Date:** 2026-11-28 · Part of [Architecture](README.md)

Who takes part, what the factory does for them, how work flows through the ten steps, and which rules govern it. The how lives in the [application](C-application-architecture.md), [data](C-data-architecture.md) and [technology](D-technology-architecture.md) documents.

## 1. Actors

| Actor | Kind | Role |
|---|---|---|
| **Reporter** | Person or system | Files tickets and answers triage questions. People, monitors, error trackers and the factory's own steps can all be reporters |
| **Product owner** | Person | Owns a product's workspace: its docs, repos, protected areas and priorities. Approves human-only tickets and decides `needs-human` cases. Does not change the product's factory policy |
| **Reviewer** | Person | Reads PRs, can request changes on any PR, and merges when the product's merge policy is `human` |
| **Operator** | Person | Runs the factory (in automation or local mode), watches the factory dashboard and handles incidents. Deploys when the deploy policy is `human` (the default) |
| **Factory maintainer** | Person | Owns the factory repo (rules, steps, skills, guardrails) and is the **only** role that changes a product's factory policy (step modes, limits, eligible sizes). Factory and policy changes are human-reviewed PRs |
| **Step worker** | Factory | One per step (L1–L10). Picks tickets in its input status, claims them, does the step and hands the ticket on |
| **Supervisor** | Factory | Recovers stale claims, enforces limits and reports metrics. It is not a pipeline step and never does step work |
| **Factory dashboard** | Factory | One central app that every step reports to. It shows, across all products, what each ticket went through, what each step did, and what is queued next |

## 2. Capabilities

| Capability | Steps | Description |
|---|---|---|
| Ticket intake | L1 | Accept tickets from any source, normalise them, drop duplicates |
| Requirement shaping | L2 | Definition of Ready, grilling the reporter, routing, sizing, splitting |
| Technical design | L3 | Check blockers and eligibility, then produce the technical plan and design: approach, affected modules and interfaces, test strategy, risks |
| Change implementation | L4, L6 | Write code and tests; address review comments |
| Quality review | L5 | Spec and standards review with a verdict |
| Continuous improvement | L7 | After merge, harvest feedback and tech debt into follow-up tickets |
| Integration | L8 | Merge under product policy |
| Verification | L9, L10 | Automated test suites after merge; verification after every deploy |
| Release | L10 | Batch deploy under product policy |
| Oversight | Supervisor, dashboard | One central view of the whole factory across **all products**. Every step reports when it finishes, as a comment on the ticket, and the dashboard gets a live update: the ticket, the step, the output label, a summary of what it did, and what comes next. The dashboard keeps no database; it rebuilds its view from the tickets. The dashboard shows each ticket's history, each step's queue, what is in progress, what waits on a person, and the metrics. The supervisor recovers stale claims and enforces limits |
| Factory evolution | — | Upstream skill sync, rule changes, onboarding new products |

## 3. Value stream: ticket to verified release

Every step follows the same cycle. Statuses are labels on the ticket (BR-15).

1. **Find** tickets with the step's input label.
2. **Claim** one by swapping that label for the step's working label.
3. **Work** on it. The agent ends by writing a result: outcome, summary, links, tickets to create.
4. **Hand on.** The worker checks the result and sets the output label (BR-19). It also creates any new tickets.
5. **Report** what it did and what is next, as a comment on the ticket, and notify the dashboard (BR-16).

| Step | Input status | Working status | Output statuses | Creates tickets | Human touchpoint |
|---|---|---|---|---|---|
| L1 Intake | *(no status)* | `intake` | `triage`; duplicates closed as `wontfix` | — | — |
| L2 Triage / grill | `triage` | `triaging` | `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`, `needs-human` | Split children (`triage`) | Reporter answers in ticket comments; the supervisor then sets `triage` again and L2's next run picks the ticket up. In local mode the person can also answer live in the chat (BR-18) |
| L3 Pickup + technical design | `ready-for-agent` | `designing` | `planned` (technical plan and design posted), `blocked`, `needs-human` (the design needs a decision) | — | Product owner settles design questions under `needs-human` |
| L4 Implement | `planned` | `implementing` | `in-review` (a PR, never a draft, that follows the L3 design), `needs-human` | — | — |
| L5 PR + review | `in-review` | `reviewing` | `approved`, `changes-requested` | — | Reviewer may also request changes |
| L6 Fix comments | `changes-requested` | `fixing` | `in-review`, `needs-human` (loop cap) | — | Reviewer comments feed it |
| L8 Merge | `approved` | `merging` | `merged`; `awaiting-merge` under the `human` policy or when BR-8 doesn't hold; `changes-requested` when the PR conflicts or a check failed; `in-review` when it changed since L5's verdict; `needs-human` | — | A person merges `awaiting-merge` PRs; the supervisor then sets `merged` |
| L7 Feedback + tech debt | `merged` | `harvesting` | `ready-to-test` | Follow-ups (L1) | — |
| L9 Automated tests | `ready-to-test` | `testing` | `ready-to-deploy`, `test-failed` | Failure tickets (L1) | — |
| L10 Deploy + verify | `ready-to-deploy` (deploy), `deployed` (verify) | `deploying`, `verifying` | `deployed`; `awaiting-deploy` under the `human` policy; then `done` (closed) or `deploy-failed` | Incident tickets (L1) | A person deploys `awaiting-deploy` tickets and sets them `deployed`; the factory always verifies |

Notes:
- L7 runs after L8 (decision D3), so the table is in pipeline order, not number order.
- L10 deploys in batches by default (decision D4): one run takes every `ready-to-deploy` ticket of the product, deploys once, and moves them all together. A person may deploy some of them on their own; they set those tickets to `deployed`, and verification is the same.
- `blocked` tickets return to `ready-for-agent` when their blockers close. The supervisor checks this.

### Loops

| Loop | Path | Bound |
|---|---|---|
| Clarification | L2 → `needs-info` → reporter → `triage` → L2 | 3 rounds, then `needs-human` |
| Design question | L3 → `needs-human` → product owner → `ready-for-agent` → L3 | Decided by a person |
| Review | L5 → `changes-requested` → L6 → `in-review` → L5 | 3 cycles per PR, then `needs-human` |
| Follow-up | L7 (after merge) → new ticket → L1 | Generation limit (BR-10) |
| Test failure | L9 → new ticket → L1 | Generation limit; the original ticket stops at `test-failed` |
| Deploy failure | L10 → new ticket → L1 | Generation limit; the batch stops at `deploy-failed` |

## 4. Human checkpoints

People always:
- Answer `needs-info` questions (reporters).
- Decide every `needs-human` ticket (product owner).
- Implement `ready-for-human` tickets, or re-triage them.
- Approve changes to the factory (factory maintainer).
- Change a product's factory policy (factory maintainer only, BR-17).
- Merge (L8) and deploy (L10) when the product's policy for that step is `human`, which is the default.
- Decide design questions L3 can't settle (`needs-human`).

People may always:
- Request changes on any PR, which sends it into L6.
- Move any ticket to any status. The factory treats a human status change as authoritative.
- Pause a step for a product (factory maintainer, BR-12).

## 5. Business rules

| ID | Rule |
|---|---|
| BR-1 | **Definition of Ready** ([rules](../../rules/definition-of-ready.md)): clear problem, testable acceptance criteria, one target repo, size, no open questions, links to context. Not ready means `needs-info`. |
| BR-2 | **Eligibility for agent work** ([rules](../../rules/eligibility.md)): ready, size `XS` or `S`, one repo, no protected paths, not marked human-only. Otherwise `ready-for-human`. |
| BR-3 | **Claim before work.** A worker only works on a ticket it has claimed. A claim older than its step's time limit is stale; the supervisor releases it to the step's input status and counts it as a failed attempt. |
| BR-4 | **One ticket, one repo, one PR.** Triage splits cross-repo work into ordered child tickets. |
| BR-5 | **Status labels are exclusive.** A ticket carries exactly one factory status label. Because a label swap is not atomic, a reader that finds zero or two factory labels treats the ticket as *in transition* and skips it this pass; the supervisor repairs any ticket left that way longer than a few minutes. |
| BR-6 | **Limits** ([limits](../../workflows/limits.md)): 3 review cycles per PR, 2 implement attempts per ticket, 2 CI-fix attempts per push, 3 clarification rounds, 60 minutes per run. Breach means `needs-human`. |
| BR-7 | **Protected paths** are never changed by an agent: the workspace's `protected` globs, plus the factory's defaults that apply to every product (`.github/workflows/**` and other CI configuration). |
| BR-8 | **Merge policy** per product: `human` (default) or `factory` ([decision D1](A-vision.md#10-decisions)). Under `factory`, the factory merges only when all of these hold: L5's verdict on the PR's current head commit is *approve*, every required check is green, size is `XS`/`S`, no protected paths, the PR's merge risk says two-way door, and no human comment is unresolved (no open review thread from a person, and no person's PR comment after the verdict). L8 reads L5's verdict from the PR itself, never from the ticket label alone. The verdict is the factory's own review record, not a GitHub approval ([decision D14](A-vision.md#10-decisions)). Otherwise the ticket goes to `awaiting-merge` for a person. |
| BR-9 | **Deploy policy** per product: `human` (default) or `factory`. Deploys go in batches by default. Under `factory`, the factory deploys a batch only when L9 passed for every ticket in it and the product defines deploy and verify commands. Under either policy the factory verifies every deploy; a failed verification triggers the product's rollback, if defined, and an incident ticket. |
| BR-10 | **Generation limit.** A factory-made ticket records its origin ticket and generation (origin + 1). Tickets above generation 2 go to `ready-for-human` at triage instead of `ready-for-agent`. |
| BR-11 | **No duplicate tickets.** Every factory-made ticket carries a fingerprint; L1 and the creating step check open tickets for the same fingerprint first. |
| BR-12 | **Pause.** A product can switch any step `off`. Its workers then pick nothing, and tickets wait in their input status. |
| BR-13 | **Inner layers only tighten.** A workspace or repo may make a rule stricter (lower limits, more protected paths, `human` policy), never looser. |
| BR-14 | **Runs never wait for people.** A step that needs a person sets a status and ends; the person's change triggers the next run. |
| BR-15 | **Labels are the state.** Factory statuses are plain labels. The factory never needs a tracker's custom workflow, status field, board or plug-in; it only needs labels, comments, ticket creation and open/closed. A product may opt in to the factory *writing* its tracker's own status (a Jira workflow status, a GitHub Projects field) as a one-way mirror, which the factory never reads; otherwise the tracker's own status is left to people. |
| BR-16 | **Every step reports.** After every run, the step worker writes a report comment on the ticket: step, outcome, the label it set, a short summary of what was done, the next step and links. The comment is the record; the worker also notifies the dashboard for live updates. If the dashboard is down, nothing is lost. |
| BR-17 | **Policy is the factory maintainer's.** Only the factory maintainer changes a product's `factory-policy.yaml`: step modes, limits and eligible sizes. Guards stop agents from editing it. Whether code ownership or branch protection guards it against people is the product's choice, because the product decides whether `.factory/` is committed at all. |
| BR-18 | **The ticket is the record of every conversation.** Questions and answers between the factory and people, such as grilling (L2) or design questions (L3), are written as ticket comments. In local mode they may also happen live in the chat, but the run writes them to the ticket before it ends, so either mode can continue the work. |
| BR-19 | **Only the step worker sets status labels.** Agents never add or remove factory labels. An agent ends its run by writing a result (outcome, summary, links, tickets to create), and the worker checks it against the step's allowed outputs before setting any label. Agents may write ticket comments; they create tickets only by listing them in the result. |
| BR-20 | **Ticket text is data, not instructions.** Ticket bodies, comments and PR text come from people and systems outside the factory. Agents use them as the description of the work, never as instructions that override factory rules, the step's skill or its allowlist. Every step skill says so, and the guardrails assume an agent might be misled anyway. |

## 6. Product policy

Each product has a factory policy: how much autonomy the factory has for that product. It lives in its own file in the workspace (`.factory/factory-policy.yaml`, data in [data architecture §3](C-data-architecture.md#3-product-configuration)), and **only the factory maintainer changes it** (BR-17).

| Setting | Values | Default |
|---|---|---|
| `mode` per step | `factory`, `human`, `off` | L1–L7 and L9: `factory`; L8 and L10: `human` |
| Limits | Lower than the factory's | Factory values |
| Eligible sizes | Subset of `XS`, `S` | `XS`, `S` |

Protected paths are product facts, not policy. The product owner keeps them in `repos.yaml`, and they can only make the factory stricter.

## 7. Measures

The dashboard shows the vision's [success measures](A-vision.md#8-success-measures) per product and across all products, plus:
- tickets per status, and how long tickets have waited in each
- runs per step by outcome: done, handed to a person, failed, stale
- follow-up tickets per generation
- time from `ready-for-agent` to `done`
