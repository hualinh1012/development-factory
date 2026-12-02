# Factory: Architecture Vision

**Status:** Accepted · **Version:** 1.0 · **Date:** 2026-11-28 · Part of [Architecture](README.md)

## 1. Why

Delivering software involves a lot of repeatable work around the code: sorting incoming requests, asking the reporter what they meant, planning, implementing small changes, opening and reviewing PRs, answering review comments, noting tech debt, merging, testing, and deploying. Most of it follows rules a team could write down. It is slow because it waits for people to notice it, not because it is hard.

The factory automates that work with AI coding agents, so people spend their time on the parts only they can do: deciding what to build, answering questions about intent, and approving what ships.

## 2. Vision statement

> A ticket goes in, and working, verified software comes out. Every step in between is done by an independent worker that picks up tickets in the right status, claims them, does its job and hands them on. People step in where judgement is needed or where the product's policy says a person must act. Anything a step finds along the way, such as a bug, tech debt or a failed deploy, becomes a new ticket that re-enters at the start.

## 3. The ten steps

| Step | Name | Done by | What it does |
|---|---|---|---|
| L1 | Intake | factory | Picks up new tickets from the tracker (from people, monitors and the factory's own steps), removes duplicates and queues them for triage |
| L2 | Triage / grill | factory ⇄ human | Checks a ticket against the Definition of Ready, asks the reporter questions when it isn't ready, routes it to a repo, sizes and splits it |
| L3 | Pickup + technical design | factory | Claims a ready ticket, checks it isn't blocked, and produces the technical plan and design that L4 will follow |
| L4 | Implement | factory | Writes the change test-first and opens a PR |
| L5 | PR + review | factory | Reviews the PR against the ticket and the repo's standards and gives a verdict |
| L6 | Optimize + fix PR comments | factory | Addresses review and human comments with new commits, within a loop cap |
| L8 | Merge | human or factory | Merges the approved PR, by a person or by the factory as the product's policy allows |
| L7 | Feedback + tech debt + follow-ups | factory | After merge: turns non-blocking feedback and tech debt from the change into follow-up tickets |
| L9 | Automated tests | factory | Runs the product's automated test suites on the merged code; failures become tickets |
| L10 | Deploy + verify | human or factory | Deploys the waiting changes as one batch and verifies the release; problems become tickets |

L7 is numbered before L8 but runs after it, so feedback and tech debt are judged on what actually shipped. The steps form a pipeline, and the pipeline contains loops:

```mermaid
flowchart LR
  T[(Ticket tracker)] --> L1[L1 Intake] --> L2[L2 Triage / grill]
  L2 -- questions --> H((Reporter)) -- answers --> L2
  L2 -- ready --> L3[L3 Pickup] --> L4[L4 Implement] --> L5[L5 PR + review]
  L5 -- changes requested --> L6[L6 Fix comments] --> L5
  L5 -- approved --> L8[L8 Merge] --> L7[L7 Feedback + tech debt] --> L9[L9 Automated tests] --> L10[L10 Deploy + verify] --> D((Done))
  L7 -- follow-up tickets --> T
  L9 -- failure tickets --> T
  L10 -- incident tickets --> T
```

## 4. Principles

1. **Pull, don't push.** Each step is an independent worker that looks for tickets in its input status. No step calls another; they communicate only through ticket status.
2. **Labels are the state machine.** A ticket's factory label says where it is, and is the single source of truth for the work. Labels exist in every tracker, so the factory needs no custom workflow, status field or plug-in in GitHub, Jira or any other tracker.
3. **Claim before work.** A worker moves a ticket to its step's working status before it starts, so no two workers do the same ticket, and a crashed run is visible and recoverable.
4. **Loops go through the front door.** Anything a step discovers becomes a new ticket that starts at L1. Nothing skips triage.
5. **Autonomous by default, human by policy.** Each product has a policy, set by the factory maintainer, that says which steps a person must do or approve. Merge (L8) and deploy (L10) default to a person. Steps that need judgement hand over to a person through a status, and never wait inside a run.
6. **Two ways to run, one process.** The same steps, statuses and claims work in automation mode (CI or any platform, scaled out) and in local mode (a chat or CLI session). Both can run against the same product at once.
7. **Ticket quality gates everything.** A ticket that isn't ready is sent back, never implemented.
8. **Every loop is capped.** Review loops, retries and chains of factory-made tickets have limits, and hitting a limit hands the ticket to a person.
9. **Product facts belong to the product.** The factory is generic. It reads each product's tracker, labels, repos and policies from that product's workspace and never hard-codes them.
10. **Inner layers only tighten.** A product or repo may make a factory rule stricter, never looser.
11. **Guardrails are mechanical.** Critical rules are enforced by hooks, permissions and branch protection, not only written down.
12. **Any agent.** The factory works with any coding agent (Claude Code, Codex, Grok and others) through small adapters.
13. **Start narrow, widen on evidence.** New steps and more autonomy are switched on per product, one at a time, when metrics show the earlier steps are trustworthy.

## 5. Scope

**In scope**
- All ten steps, for products whose code lives in git repos with a supported ticket tracker and git host.
- Several products served by one factory, each with its own workspace.
- Per-product autonomy policy for every step.
- A supervisor that recovers stuck claims and enforces limits.
- A central **factory dashboard**: every step reports to it, and it shows the whole factory across all products.

**Out of scope (for now)**
- Large or architectural tickets (above size `S`) for agent implementation. These stay human, and triage can split them.
- Product decisions: what to build and why stays with people.
- Production access beyond what the product's own deploy pipeline exposes.

**Anti-goals** (failure even if it technically works)
- A factory that produces plausible but wrong PRs faster than people can review them.
- Loops that never end: factory-made tickets breeding more tickets.
- Product-specific knowledge leaking into the factory.
- An agent able to change or switch off its own guardrails.

## 6. Layers and steps: naming

Two numbering schemes exist, so they are named differently:

| Term | Meaning |
|---|---|
| **Factory layer** | This repo: generic process, rules, skills, tooling (the spec's former "L1") |
| **Workspace layer** | One product's docs, repo list and factory policy (former "L2") |
| **Repo layer** | One product code repo (former "L3") |
| **Factory ops repo** | Where automation mode runs: the products served, step workflows, secrets, dashboard deployment |
| **Step L1–L10** | The pipeline steps in §3 |

From here on, "L1"–"L10" always means a pipeline step.

## 7. Stakeholders

| Stakeholder | Wants |
|---|---|
| Product owner | Tickets turned into shipped changes quickly, with no surprises |
| Reporter | To be asked good questions once, and to see progress on their ticket |
| Reviewer / maintainer | Small, explained PRs; the right to say no; fewer trivial reviews |
| Operator | One place to see the whole factory across all products; a factory that is recoverable and cheap to run |
| Factory maintainer | One generic factory that serves many products without forks; control over how much autonomy each product gets |

## 8. Success measures

| Measure | Initial target |
|---|---|
| Eligible tickets that reach a PR | ≥ 70 % |
| Agent PRs merged without human code edits | ≥ 50 % |
| Median time from `ready-for-agent` to PR opened | < 2 h |
| Revert rate of agent PRs | ≤ human baseline |
| PRs that hit the review-loop cap | < 15 % |
| Claims recovered by the supervisor (crashed runs) | < 5 % of runs |
| Duplicate tickets created by the factory | 0 |

## 9. Where we are

| Phase | Scope | State |
|---|---|---|
| 0. Scaffold | Factory repo, workspace contract, guardrails, launcher, skills, first product onboarded | Merged |
| 1. Pull pipeline core | Tracker adapter, claim protocol, step definitions for L1–L10, both run modes, supervisor, factory dashboard | Merged and tagged `v0.1.0`; conformance reviews [before](../phases/phase-1/conformance-review-before-build.md) and [after](../phases/phase-1/conformance-review-after-build.md) the build, and the [build log](../phases/phase-1/build.md) |
| 1b. Optimize | What the first live rounds on a product showed | In progress: the [rounds' retro](../phases/phase-1-optimize/retro-first-rounds.md) and the [log](../phases/phase-1-optimize/log.md) |
| 2. Front of the pipeline | L1, L2, L3 live on one product | Tried in chat mode, not yet run regularly |
| 3. Build loop | L4, L5, L6 live, with a person merging | Tried in chat mode, not yet run regularly |
| 4. Ship loop | L8, L7, L9, L10 under per-product policy | Tried up to the L10 hand-over, with a person merging; no deploy verified |
| 5. Widen | More products, larger sizes, more autonomy where metrics allow | Not started |

## 10. Decisions

| # | Decision | Outcome |
|---|---|---|
| D1 | Who merges (L8) and deploys (L10)? | **Decided:** a per-product policy, `human` or `factory`, **default `human`**. The factory acts only when [BR-8](B-business-architecture.md#5-business-rules) / [BR-9](B-business-architecture.md#5-business-rules) hold |
| D2 | What does L3 do? | **Decided:** pickup **includes technical planning and design**, before any implementation. L4 implements the design L3 published |
| D3 | When does L7 run? | **Decided:** **after merge** (L8), on the change that shipped |
| D4 | Deploy per ticket or in batches? | **Decided:** **batches by default**. A person may deploy some tickets separately; the process and statuses are the same either way |
| D5 | Where do workers run? | **Decided:** two modes. **Automation mode** runs fully automated on GitHub Actions or any platform, and scales out. **Local mode** runs from a chat or CLI session. See [technology §2](D-technology-architecture.md#2-where-the-factory-runs) |
| D6 | Rename the layer terms as in §6? | **Decided:** yes |
| D7 | Does the dashboard have a database? | **Decided:** not in this version. It's a Python app that rebuilds its view from the tickets, and every step report is a ticket comment |
| D8 | Bot identity | **Decided:** a GitHub App |
| D9 | Where do automation workflows live? | **Decided:** in a separate factory ops repo, with the products served, step workflows and secrets |
| D10 | Which model does each step use? | **Decided:** a model tier per step, chosen per run. For example, L4 uses a cheaper model when the L3 design is low-complexity with no open points, and moves up a tier on retry. The factory maintainer can override it per product |
| D11 | How does L2 grill people? | **Decided:** automation mode through ticket comments; local mode through ticket comments and live chat. The ticket is always the record ([BR-18](B-business-architecture.md#5-business-rules)) |
| D12 | Who changes a product's factory policy? | **Decided:** the factory maintainer only ([BR-17](B-business-architecture.md#5-business-rules)) |
| D13 | Do PRs opened by people go through L5–L10? | **Decided:** yes; a person's PR gets `in-review` and enters at L5 |
| D14 | Does merging need a GitHub approval from a second identity? | **Decided:** not in 1.0, because most products are solo. One GitHub App opens and reviews PRs; L8 trusts L5's recorded verdict on the current head commit ([BR-8](B-business-architecture.md#5-business-rules)). A separate reviewer App can come later for teams |
| D15 | Which run mode leads in 1.0? | **Decided:** local mode. Automation mode's idle cost (scheduled jobs with empty queues) is accepted; a queue-checking dispatcher comes when automation becomes the main mode |
| D16 | How are agents kept from steering the pipeline? | **Decided:** only the step worker sets labels ([BR-19](B-business-architecture.md#5-business-rules)); ticket text is data, never instructions ([BR-20](B-business-architecture.md#5-business-rules)); CI config is protected by default; agents get short-lived, step-scoped tokens and never the App key |
