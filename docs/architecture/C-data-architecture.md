# Factory: Data Architecture

**Status:** Accepted · **Version:** 1.0 · **Date:** 2026-11-28 · Part of [Architecture](README.md)

What information the factory uses, which system owns each piece, and the formats it uses. Principle: **one fact, one owner**. The factory stores almost nothing of its own; the ticket tracker and git host hold the state of the work.

## 1. Entities and owners

| Entity | Owner (source of truth) | Written by | Read by |
|---|---|---|---|
| **Ticket**: title, body, comments | Ticket tracker | Reporters, L1, L2, L7, L9, L10 | All steps |
| **Ticket status** | Ticket tracker: one factory status **label** (never the tracker's own status field) | Step workers, people | All steps, supervisor, dashboard sync |
| **Claim**: step, run, time | Ticket tracker (working status + claim comment) | Step worker | Step worker, supervisor |
| **Ticket links**: parent/child, blocked-by, origin | Ticket tracker (native links, else body markers) | L2 (splits), L7, L9, L10 | L3, supervisor |
| **Technical design** for a ticket | Ticket tracker (a design comment), or a design doc in the repo when large | L3 | L4, L5 |
| **Branch, commits, PR, review** | Git host | L3, L4, L6, L5, people | L5–L9 |
| **CI check results** | Git host / CI | CI | L8, L9 |
| **Product configuration**: tracker, repos, protected paths, deploy commands | Workspace `.factory/repos.yaml` | Product owner (by PR) | All components |
| **Product factory policy**: step modes, limits, eligible sizes | Workspace `.factory/factory-policy.yaml` | Factory maintainer only | All components |
| **Conversations** with people (grilling, design questions) | Ticket comments, in both run modes | L2, L3, people | All steps, dashboard |
| **Product context**: architecture, ADRs, glossary | Workspace docs | People, L2 (glossary, ADRs) | Agents |
| **Tracker how-to, status → label map** | Workspace `.factory/` | Product owner | Agents, tracker adapter |
| **Factory process**: steps, statuses, limits, rules, model tiers | Factory `workflows/`, `rules/` | Factory maintainer (by PR) | All components |
| **Products served** in automation mode: workspace URL, factory version, enabled | Factory ops repo `products.yaml` | Factory maintainer / operator (by PR) | Automation workflows, dashboard |
| **Skills and their upstream origin** | Factory `skills/<group>/`, `skills.lock.yaml` | Factory maintainer, skill sync | Agents |
| **Run record** | The step report comment on the ticket; also `runs/*.jsonl` on the machine that ran it (debugging only, not needed for anything) | Step worker, launcher | Dashboard (from the comment) |
| **Step report**: what a run did, its summary, what's next | Ticket tracker (a report comment on the ticket) | Step worker, supervisor, local conductor | Dashboard, people |
| **Dashboard view**: queues, timelines, metrics | Nobody: held in the dashboard's memory and rebuilt from the tickets at any time | Dashboard sync | Dashboard UI, local conductor |

The factory never copies a fact from its owner. For example, it reads label strings from the workspace map on every run, and never caches them in the factory.

## 2. Status label catalogue

A factory status is a **label** on the ticket ([BR-15](B-business-architecture.md#5-business-rules)). The factory never reads a tracker's own status field, workflow, board or custom fields, so it works on GitHub, Jira, Linear or anything with labels, comments and open/closed, with no setup beyond creating the labels. The tracker's own status belongs to people, unless the product opts in to a one-way mirror: the labels doc's `Tracker status` column names the tracker status the worker *writes* after each label swap, best effort and never read back. The factory closes tickets when they reach `done` or `wontfix`, unless the product sets `tracker.close: {}` (a person closes); an intake filter (`tracker.intake`) narrows which unlabelled tickets enter L1. These settings are described in the [workspace contract](../../contract/workspace-contract.md).

The status label is the queue. Each status has exactly one **consumer**: the step (or person) that acts on it. A working status always belongs to the step that set it. Which step sets each label is in [B §3](B-business-architecture.md#3-value-stream-ticket-to-verified-release).

| Status | Kind | Consumer |
|---|---|---|
| *(none)* | queue | L1 |
| `intake` | working | L1 (supervisor if stale) |
| `triage` | queue | L2 |
| `triaging` | working | L2 |
| `needs-info` | waiting on a person | Reporter answers → supervisor sets `triage` |
| `ready-for-agent` | queue | L3 |
| `ready-for-human` | waiting on a person | People |
| `designing` | working | L3 |
| `blocked` | waiting | Supervisor → `ready-for-agent` when blockers close |
| `planned` | queue | L4 |
| `implementing` | working | L4 |
| `in-review` | queue | L5 |
| `reviewing` | working | L5 |
| `changes-requested` | queue | L6 |
| `fixing` | working | L6 |
| `approved` | queue | L8 |
| `merging` | working | L8 |
| `awaiting-merge` | waiting on a person | Reviewer merges → supervisor sets `merged` |
| `merged` | queue | L7 |
| `harvesting` | working | L7 |
| `ready-to-test` | queue | L9 |
| `testing` | working | L9 |
| `test-failed` | waiting | People (a fix ticket was created) |
| `ready-to-deploy` | queue | L10 (deploy) |
| `deploying` | working | L10 |
| `awaiting-deploy` | waiting on a person | Operator deploys → sets `deployed` |
| `deployed` | queue | L10 (verify) |
| `verifying` | working | L10 |
| `deploy-failed` | waiting | Operator (an incident ticket was created) |
| `needs-human` | waiting on a person | Product owner |
| `wontfix` | final (closed) | — |
| `done` | final (closed) | — |

L10 is the one step with two input statuses. `ready-to-deploy` starts a batch deploy, and `deployed` starts verification. Under the `human` deploy policy, a person does the deploy, and the factory still does the verification.

Sizes (`XS`, `S`, `M`, `L`) are separate labels set by L2.

Each workspace maps every status to its own label string in its labels doc. The factory default is the status name itself, with `triage` mapped to `needs-triage`.

## 3. Product configuration

Two files in the workspace, with different owners.

**`repos.yaml`: product facts, owned by the product owner** (workspace contract v2, extending v1):

```yaml
contract_version: 2
factory_version: v0.1.0
product: example
tracker:                         # new: how the tracker adapter reaches the tracker
  type: github
  repo: example/example
deploy:                          # new: product-level deploy, verification and rollback (L10)
  command: "make deploy ENV=prod"
  verify: "make smoke ENV=prod"
  rollback: "make rollback ENV=prod"
protected: ["**/migrations/**"]   # added to the factory defaults (.github/workflows/** and other CI config)
repos:
  - name: example-api
    url: https://github.com/example/example-api.git
    branch: main
    owns: [billing, public-api]
    protected: ["internal/auth/**"]
    commands:
      test: "make test"
      lint: "make lint"
      e2e: "make test-integration"   # new: used by L9
```

**`factory-policy.yaml`: factory autonomy, owned by the factory maintainer only** ([BR-17](B-business-architecture.md#5-business-rules)). Agents may never edit it; a product that commits `.factory/` can also guard it with `CODEOWNERS` and branch protection.

```yaml
policy_version: 1
steps:                           # omitted steps use factory defaults
  L8: {mode: human}              # factory | human | off; L8 and L10 default to human
  L10: {mode: human, batch: true}  # batch deploys are the default
limits:                          # optional; may only be lower than the factory's
  review_cycles: 2
eligible_sizes: [XS, S]
models:                          # optional; override the factory's model tier per step
  L5: {tier: large}
  L4: {by_complexity: {low: small, medium: medium, high: large}}
  L2: {pin: {claude: claude-sonnet-5-5}}   # pin a specific model for one agent
```

## 4. Markers in tickets and PRs

The factory records its own bookkeeping as markers that people don't see but every run can read back. Format: `<!-- factory:<kind> key=value … -->`. On GitHub and GitLab a marker is an HTML comment in the comment body. Jira shows HTML comments as text, so its tracker moves a comment's markers into the comment's `factory` property and puts them back at the end of the body when it reads, so every reader parses them the same way. Markers in a ticket's body (`origin`, `fingerprint`) stay in the body on every tracker.

| Marker | Where | Written by | Purpose |
|---|---|---|---|
| `claim step= run= at=` | Ticket | Step worker | Claim protocol. The run deletes its claim comment once its report or release is posted |
| `release step= run= reason=` | Ticket | Worker, supervisor | Undo a claim |
| `origin ticket= step= generation=` | Ticket body | L7, L9, L10 | Where a factory-made ticket came from (BR-10) |
| `fingerprint value=` | Ticket body | L7, L9, L10 | Duplicate detection (BR-11) |
| `design complexity= open_points=` | Ticket | L3 | The technical plan and design L4 follows: approach, modules and interfaces touched, test strategy, risks. `complexity` (`low`, `medium`, `high`) and `open_points` choose L4's model tier |
| `batch id= tickets=` | Tickets in a deploy, in the report comment | L10 | Which tickets went out together |
| `report {json}` | Ticket | Step worker | The step report: the record of every run ([§6](#6-step-report)) |
| `verdict value= sha= risk= run=` | PR | Step worker, from L5's result | L5's verdict on one head commit, and whether the change is a two-way door; L8 merges only on a signed `approve` for the current head ([BR-8](B-business-architecture.md#5-business-rules)) |

**Counting.** Loop counts come from the worker's own markers, never from markers an agent writes: failed attempts are `release` markers since the ticket was last handed on, review cycles are L6 `report`s that set `in-review`, clarification rounds are L2 `report`s that set `needs-info` ([limits](../../workflows/limits.md)). L3's design (`complexity`, `open_points`) and blockers (`blocked_by`) travel in its `report`.

**Signatures.** Markers that steer the pipeline (`claim`, `release`, `report`, `verdict`, `origin`, `fingerprint`, `batch`) end with `sig=<hmac>` when the worker holds `FACTORY_SIGNING_KEY`. Agents never hold that key, so they can comment but can't forge a verdict or reset a count; readers ignore unsigned or badly signed markers. A product running without a key gets no factory merges.

**Fingerprint.** A stable hash of what the finding is about, not its wording:
- L7: repo + file + finding kind
- L9: repo + failing test id
- L10: product + failing check

## 5. Local run log

The machine that runs a step also appends one JSON line to `runs/<date>.jsonl`, for debugging on that machine. Nothing depends on it; the report comment ([§6](#6-step-report)) is the record.

```json
{"ts": "2026-11-28T10:00:00Z", "run": "r-7f3a", "mode": "automation", "product": "example", "step": "L4",
 "ticket": "42", "repo": "example-api", "agent": "claude", "model": "tier:medium", "model_name": "sonnet",
 "factory_version": "v0.1.0", "claim": "won", "duration_s": 812,
 "outcome": "handed-on", "status_after": "in-review", "exit_code": 0}
```

`mode` is `automation` or `local`. `outcome` is one of `handed-on`, `to-human`, `failed`, `timeout`, `lost-claim`, `nothing-to-do`, `agent-missing`.

## 6. Step report

After every run the step worker writes one **report comment** on the ticket: one comment per run. That comment is the record. It has a readable part, written for people and laid out the same way every time so an agent can read it too, and a hidden marker with the data:

```markdown
✅ **L4 Implement** · handed on
**Status:** `planned` → `in-review` · **Next:** L5 PR + review (the factory)
**Repo:** example-api · **Run:** `r-7f3a` · claude sonnet · 13 min 32 s · $0.42

#### Summary
Implemented the CSV export with 6 tests; opened PR #57.

#### Links
- **PR:** https://…/pull/57
<!-- factory:report {"v":1,"run":"r-7f3a","mode":"automation","step":"L4","agent":"claude",
  "model":"tier:medium","model_name":"sonnet","usage":{"cost_usd":0.42,"input_tokens":81000,"output_tokens":5200},
  "outcome":"handed-on","label_before":"planned","label_after":"in-review",
  "next":"L5","links":{"pr":"https://…/pull/57"},"created_tickets":[],"duration_s":812,
  "ts":"2026-11-28T10:13:32Z"} -->
```

**Layout.** Three header lines, then `####` sections, each only when it has something to say:
- **Headline:** an icon, the step, and the outcome in plain words: ✅ handed on, 🙋 needs a person, ⏸️ blocked, 🏁 ticket done, 🚫 closed as won't fix.
- **Status** (`before` → `after`) and **Next**: the step that picks the ticket up, or who must act.
- **Repo**, **Size** (from L2), and **Run**: run id, agent and model, duration, cost.
- **Summary:** the result's `summary`.
- **Action needed:** what a person must do, when the ticket lands in a status that waits for one.
- **Details:** the result's `comment` (a brief, a design, questions) under the AI disclaimer; its headings are demoted under this section.
- **Links:** the result's links, and the tickets the run created or found already filed.

The comment is written in Markdown; the Jira tracker converts it to wiki markup. A failed attempt leaves a shorter comment holding its `release` marker: ⚠️ the step, which attempt of how many failed, the run id, and a **Reason** section.

The worker then sends the same data, plus `product`, `ticket` and `ticket_title`, to the dashboard as a live update.

**Rules**
- **The tracker owns everything.** The dashboard holds a copy in memory and rebuilds it from labels and factory comments. When the two disagree, the tracker wins.
- Reports are idempotent on `run`. A rebuild and a live update for the same run are the same report.
- If the dashboard is down, nothing is lost and nothing is retried: the next rebuild reads the comment.
- `model` is the tier and `model_name` the model the agent ran; `usage` (cost and tokens) comes from the agent adapter when the agent reports it. The launcher writes them to `run.json` beside the result folder, outside the agent's reach.
- A failed run writes no report: its `release` marker is its record, and carries `outcome`, `at`, `model_name` and `cost_usd`, so the dashboard counts it after a rebuild.
- Long runs may post `progress` notifications to the dashboard. They are live-only and never written to the ticket.

### Step result (`result.json`)

The agent ends every run by writing this file in the run's result folder (the one place a read-only step may write). The worker reads it, validates it, and only then writes the report comment and sets labels ([BR-19](B-business-architecture.md#5-business-rules)):

```json
{"outcome": "handed-on", "label": "in-review",
 "summary": "Implemented the CSV export with 6 tests; opened PR #57.",
 "links": {"pr": "https://…/pull/57"},
 "create_tickets": [{"title": "Flaky date parsing in export", "body_file": "followup-1.md",
                     "fingerprint": "repo:example-api|kind:techdebt|file:export/dates.py"}],
 "verdict": null}
```

`label` must be one of the step's allowed outputs. Otherwise the worker releases the claim. Step-specific fields (`repo` and `size` from L2, `design` and `blocked_by` from L3, `verdict` with `merge_risk` from L5) and the validation rules are in [workflows/steps.md](../../workflows/steps.md#result-json).

## 7. Data rules

- **No secrets** in tickets, comments, run records or logs. Guards scan commits; agents never read `.env*`, `*.pem` or `*.key`.
- **Tickets are the audit trail.** Every status change by the factory comes with a comment that says why, and names the run.
- **Everything is rebuildable from the tickets.** The factory keeps no data that a tracker doesn't also hold.
- **The dashboard has no storage.** It holds titles, labels and step reports in memory, never ticket bodies, code or secrets. Summaries are written for people and must not quote secrets.
- **Factory-made tickets are labelled** with their origin step, so people can filter them.
