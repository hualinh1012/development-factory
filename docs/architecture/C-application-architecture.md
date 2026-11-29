# Factory: Application Architecture

**Status:** Accepted · **Version:** 1.0 · **Date:** 2026-11-28 · Part of [Architecture](README.md)

The software components of the factory, what each one is responsible for, and how they work together. Business rules (BR-n) are in the [business architecture](B-business-architecture.md); the records the components read and write are in the [data architecture](C-data-architecture.md).

## 1. Component map

```mermaid
flowchart TB
  subgraph Factory repo
    UP[Automation runner<br/>or local conductor]
    W[Step worker<br/>factory-step]
    SUP[Supervisor]
    TA[Tracker adapters<br/>github, …]
    AA[Agent adapters<br/>claude, codex, …]
    RUN[Launcher<br/>factory-run]
    SK[Skills<br/>skills/]
    G[Guards + git hooks]
    BS[Bootstrap]
    SY[Skill sync]
    LOG[(Run log)]
  end
  subgraph Dashboard app
    API[Report API]
    SYNC[Tracker sync]
    MEM[(In-memory view)]
    UI[Web UI]
  end
  subgraph Product workspace
    CFG[repos.yaml + factory-policy.yaml]
    DOCS[AGENTS.md, tracker + label docs]
  end
  TR[(Ticket tracker)]
  GH[(Git host)]
  AG[Coding agent CLI]

  UP --> W
  UP --> SUP
  W -- list / claim / set status --> TA --> TR
  W --> RUN --> AA --> AG
  AG -- follows --> SK
  AG -- git, gh --> GH
  AG -. checked by .-> G
  W --> LOG
  SUP --> TA
  SUP --> LOG
  W -- report comment --> TA
  W -- notify --> API --> MEM
  SUP -- report --> API
  SYNC -- list by label, all products --> TA
  SYNC --> MEM --> UI
  BS --> CFG
  W --> CFG
  RUN --> DOCS
```

## 2. Components

| Component | Responsibility |
|---|---|
| **Step definitions** (`workflows/steps.yaml`) | For each step L1–L10: input status, working status, allowed outputs, skill, timeout, allowlist, whether it needs a repo, default mode, model tier |
| **Step worker** (`bin/factory-step <step> <product>`) | One pass of one step: find candidates, claim one, run it, verify the outcome, release or hand on |
| **Automation runner** (workflow templates in the factory, deployed in the factory ops repo; GitHub Actions first) | Runs step workers and the supervisor unattended for every product listed in the ops repo: one workflow per step, on schedules (and later forwarded events), scaled out |
| **Local conductor** (`factory` skill + `bin/factory-up`) | Runs the pipeline from a chat or CLI session: the session claims tickets (`factory-step claim`), hands each one to a sub-agent running the step's skill, and has the worker check the result (`factory-step complete`) |
| **Supervisor** (`bin/factory-supervise`) | Releases stale claims, unblocks `blocked` tickets, sets `merged` when a person merged, enforces limits, reports to the dashboard |
| **Tracker adapter** (`trackers/<type>/`) | The only code that talks to a ticket tracker: list by label, claim, swap labels, comment, create, link, close. Uses labels only, never the tracker's workflow or status fields |
| **Launcher** (`bin/factory-run`) | Start an agent in the right folder with the three layers, the step's skill, allowlist and guardrails; log the run |
| **Agent adapters** (`adapters/<agent>/`) | Translate the launcher's request into one agent CLI's flags, including the model for a tier (`models.yaml`) |
| **Skills** (`skills/<group>/`, discovered through `.agents/skills/`) | The instructions for each step's judgement work, and the product skills that prepare a product for the pipeline. Grouped by origin: `factory` (ours) and one folder per upstream |
| **Guards + git hooks** (`guards/`, `githooks/`) | Mechanical guardrails for every agent |
| **Bootstrap** (`bin/bootstrap.sh`) | Build or update a product tree on any machine or runner |
| **Contract validator** (`bin/lib/contract.sh`) | Check a workspace provides what the factory needs, including that `factory-policy.yaml` is owned by the factory maintainer in `CODEOWNERS` |
| **Skill sync** (`bin/sync-upstream-skills`) | Bring upstream skill changes into the factory's own copies |
| **Run log** (`runs/*.jsonl`) | One record per run; the local fallback when the dashboard can't be reached |
| **Factory dashboard** (`dashboard/`) | One small monolithic Python app for all products, with **no database**: it rebuilds its view from the trackers and is kept live by notifications from step workers |
| **Reporter** (`bin/lib/factory/report.py`) | After every run: writes the step report as a ticket comment (the record), then notifies the dashboard (best-effort, no retry needed) |

## 3. The step worker

Every step uses the same worker. Only its configuration and skill differ.

```mermaid
sequenceDiagram
  participant S as Scheduler
  participant W as Step worker
  participant T as Tracker adapter
  participant R as Launcher + agent
  participant D as Dashboard
  S->>W: run step Lx for product P
  W->>W: step mode for P is "factory"? else exit
  W->>T: list tickets in input status (oldest first)
  T-->>W: candidates
  loop until one claim succeeds or none left
    W->>T: claim(ticket, input → working, run id)
    T-->>W: won / lost
  end
  W->>R: run skill for ticket (headless, step allowlist, timeout)
  R-->>W: exit code + result.json
  alt result is valid and its outcome is an allowed output
    W->>T: create requested tickets (fingerprinted)
    W->>T: set-status(ticket, working → output)
  else run failed, timed out or result invalid
    W->>T: release(ticket, working → input), attempt += 1
  end
  W->>D: report(product, ticket, step, outcome, label, summary, next)
```

Rules the worker enforces:
- **One ticket per pass.** The scheduler calls the worker again for the next ticket. This keeps runs short and failures isolated.
- **Only the worker sets labels** ([BR-19](B-business-architecture.md#5-business-rules)). The agent ends its run by writing `result.json` ([data §6](C-data-architecture.md#6-step-report)): outcome, summary, links and tickets to create. The worker checks that the outcome is one of the step's allowed outputs, then creates the tickets and sets the label. Agents have no tracker write access except comments, so an agent can't move its own ticket past review.
- **Steps without an agent.** L1 duplicate checks and L8 merges under the factory policy can run as plain scripts. The step definition says `runner: script` or `runner: agent`.
- **A checkout per run.** A run that needs a repo works in its own git worktree under the work folder, detached at the PR's head (L5, L6) or the fetched tip of the repo's `branch` (the rest), and the worker removes it when the run ends. L9 tests that tip, and fails when it can't be fetched or lacks the PR's merge commit. Guards apply the rules of the workspace the repo's main checkout sits in. For L5, L6 and L7 the worker also writes the PR's reviews, comments and inline threads to `pr-review.json` in the result folder.
- **Policy `human`.** For L8 and L10 the worker still claims, but instead of acting it hands the ticket to a person (`awaiting-merge`, `awaiting-deploy`). The supervisor notices when the person has merged; the operator marks deployed tickets `deployed`, and L10 then verifies them.
- **Batch steps.** L10 claims every ticket in `ready-to-deploy` for the product in one pass, deploys once and moves them together (decision D4).

## 4. Claim protocol

GitHub labels, like most trackers, have no atomic "change only if still X", so a claim is two-phase:

1. **Mark.** Post a claim comment `<!-- factory:claim step=L4 run=<run-id> at=<utc> -->`, then add the working label and remove the input label.
2. **Verify.** Re-read the ticket. The claim is won only if (a) the working label is present, and (b) this run's claim comment is the earliest one for this step after the ticket's latest `report` or `release` marker (that marker is when it entered the input status). A losing run deletes its own claim comment, leaves the labels to the winner, and moves on.

**Label swaps are not atomic.** Adding one label and removing another are separate API calls on most trackers, so a ticket can briefly carry zero or two factory labels. Every reader (worker, supervisor, dashboard) treats that as *in transition* and skips the ticket for this pass. A swap always adds the new label before removing the old one, so a crash leaves two labels (visible) rather than none (lost). The supervisor repairs tickets left in transition for more than a few minutes, using the latest claim, release or report marker to decide which label is right ([BR-5](B-business-architecture.md#5-business-rules)).

The verify step is what makes scaling safe. Automation mode may run several workers per step at once (`max_parallel` in the step definition, default 1), and local and automation mode may even run against the same product at the same time. Each candidate ticket is claimed by exactly one of them. Steps that act on the whole product, like L10 deploy, always run one at a time (`max_parallel: 1`).

**Release.** The worker, or the supervisor for stale claims, sets the input status again and posts `<!-- factory:release step=L4 run=<run-id> reason=<…> -->`.

## 5. Step catalogue

| Step | Skill | Runner | Needs repo | Main tools |
|---|---|---|---|---|
| L1 Intake | `intake` (new) | script, with agent fallback for fuzzy duplicates | no | tracker |
| L2 Triage / grill | `triage` (adapted) | agent | no | ticket comments, workspace docs |
| L3 Pickup + technical design | `design` (new; builds on `codebase-design` and the workspace architecture docs) | agent | yes | ticket comments, repo (read only), workspace docs |
| L4 Implement | `implement` + `tdd` + `pr` | agent | yes | git, repo commands, gh pr create |
| L5 PR + review | `code-review` | agent | yes | gh pr review (posts the factory verdict on the head commit) |
| L6 Fix comments | `feedback` | agent | yes | git, repo commands |
| L8 Merge | `merge` (new) | script | yes | gh pr merge (only here, only under `factory` policy) |
| L7 Feedback + tech debt | `harvest` (new) | agent | yes | gh pr view; follow-ups listed in its result |
| L9 Automated tests | `verify-tests` (new) | script + agent to write failure tickets | yes | repo `e2e` commands, CI status |
| L10 Deploy + verify | `deploy` (new) | script + agent to diagnose failures | no (product level) | workspace deploy, verify, rollback commands |
| Supervisor | — (no skill) | script | no | tracker, dashboard |

**L3 design output.** A design comment on the ticket (for larger tickets, a design doc in the repo linked from it) covering:
- the approach, and the alternatives it rejected
- modules and interfaces touched
- data or contract changes
- the test strategy
- risks, including whether the change is a one-way door

L4 implements that design, and L5 reviews the PR against both the ticket and the design. When the design needs a decision a person must make, L3 sets `needs-human`.

### Model per step

Each run uses a **model tier**, not a model name, so the choice works with any agent ([decision D10](A-vision.md#10-decisions)):
- **Tiers:** `small` (fast, cheap), `medium`, `large` (strongest reasoning).
- **Where the names come from:** each agent adapter maps the tiers to its own models in `adapters/<agent>/models.yaml`, for example Claude: Haiku / Sonnet / Opus.

| Step | Default tier | Chosen per run by |
|---|---|---|
| L1 Intake | small | — |
| L2 Triage / grill | medium | — |
| L3 Pickup + technical design | large | — (design is where reasoning pays off most) |
| L4 Implement | by complexity | The L3 design: `low` complexity and no open points → `small`; `medium` → `medium`; `high` → `large` |
| L5 PR + review | large | — |
| L6 Fix comments | by complexity | The size of the requested changes; at least L4's tier |
| L7 Feedback + tech debt | small | — |
| L8 Merge | none (script) | — |
| L9 Automated tests | small | Only when writing failure tickets |
| L10 Deploy + verify | medium | Only when diagnosing a failure |

**Rules**
- **Escalate on retry.** A retry after a failed attempt runs one tier up (a second implement attempt moves `small` → `medium`).
- **Defaults** live in the factory's step definitions.
- **Per-product overrides** live in the product's `factory-policy.yaml`, so only the factory maintainer changes them. An override can set a different tier, or pin a specific model for one agent.
- **Recorded.** Every step report records the tier and the model actually used, so the dashboard can show cost and success rate per tier and per step. That is the evidence for moving a step to a cheaper tier.

## 6. Run modes

Both modes use the same step definitions, statuses, claim protocol, skills and guardrails. Only what drives the workers differs.

| | Automation mode | Local mode |
|---|---|---|
| Driven by | A platform: GitHub Actions first, any CI or job runner later | A person's chat session (Claude Code, Codex, …) or `bin/factory-up` in a terminal |
| Workers | One job per step pass, from platform templates; `max_parallel` workers per step | The session itself picks and claims; each claimed ticket goes to a **sub-agent** running the step's skill; sub-agents for different tickets can run in parallel |
| Triggers | Schedules plus tracker and git-host events | The person (`run L2`, `run the pipeline once`, `keep going`) or the `factory-up` loop |
| Human gates | Through labels and ticket comments only | Through labels and ticket comments, and live in the chat; whatever is said in the chat is written back to the ticket ([BR-18](B-business-architecture.md#5-business-rules)), so the other mode can continue |
| Scales by | Adding runners | The session's sub-agent limit |
| Good for | Running products unattended | Developing the factory, onboarding a product, supervised runs |

**Local conductor skill (`factory`).** In a chat, the conductor:
1. reads the product's factory policy
2. lists each step's queue and shows the pipeline state
3. for the steps the person asks for, claims tickets with the tracker adapter
4. dispatches one sub-agent per claimed ticket, with the step's skill and the launcher's context
5. checks each result status, releases failed claims and reports

It never does step work in its own context, so the session stays small and each ticket gets a fresh agent.

## 7. Factory dashboard

One small, monolithic web app that oversees every product the factory works on ([business capability: Oversight](B-business-architecture.md#2-capabilities)). It is the place people look; the tracker remains the source of truth.

**No database.** Everything the dashboard shows can be rebuilt from the tickets, so this version keeps it all in memory ([decision D7](A-vision.md#10-decisions)):
- **The record is the ticket.** After every run, the step worker writes a **step report comment** on the ticket: a short summary for people, plus a hidden marker carrying the report's data ([data §6](C-data-architecture.md#6-step-report)). Claims, releases, attempts, designs and conversations are already ticket comments.
- **Rebuild on start.** On start, and every few minutes after, the dashboard lists each product's tickets with factory labels through the tracker adapters and reads their factory comments. That gives it each step's queue, each ticket's timeline with every step's summary, the run history and the metrics. Tickets no step has touched yet (new ones, or ones a person moved by hand) appear too.
- **Live updates.** After writing the report comment, the step worker also sends the same report to the dashboard, so the view updates at once instead of at the next rebuild. If the dashboard is down, nothing is lost: the next rebuild reads the comment.

The agent writes the summary: each step skill ends by writing `summary.md` for its run, and the worker posts it. Agents report through the worker, not by calling the dashboard themselves, so every agent CLI works and nothing depends on an agent remembering to call.

The trade-off: history covers what is in the trackers. Rebuild time grows with the number of tickets, so the sync reads only tickets updated since its last pass and does a full rebuild only on start. A database can be added later as a cache, without changing the data's owner.

**What it shows**

| View | Content |
|---|---|
| Portfolio | Every product: tickets per step, items waiting on a person, failures, today's throughput |
| Product pipeline | The ten steps as columns: queued, in progress (claimed, by which run, for how long), and output per step |
| Ticket timeline | Every step the ticket went through, with each step's summary, links, timings and what comes next |
| Needs a person | `needs-info`, `needs-human`, `ready-for-human`, `awaiting-merge`, `awaiting-deploy`, failures, across all products, oldest first |
| Runs | Recent runs by step, agent and outcome; stale claims; cost |
| Metrics | The success measures, per product and overall |

**What it doesn't do**
- It never changes tickets and never starts runs. That keeps it a read-only, low-risk observer, so the factory works without it. Actions stay in the tracker, the run modes and the CLI.
- It stores nothing on disk. It holds titles, labels and step reports in memory, never ticket bodies or code.

**Interface.** `POST /api/v1/reports` (JSON, authenticated with a per-product token; a live-update notification, not the record). `GET /api/v1/products/{p}/pipeline` and `GET /api/v1/tickets/{product}/{id}` for the UI and for the local conductor, which can show the same view in chat.

## 8. Interfaces

**Tracker adapter** (`trackers/<type>/adapter`, one executable with subcommands; JSON in and out):

| Command | Does |
|---|---|
| `list --status <s> [--limit n]` | Open tickets with that status, oldest first; `none` lists tickets with no factory status (L1's queue) |
| `get <id>` | Ticket with labels, body, comments and links |
| `claim <id> --from <s> --to <s> --step <Lx> --run <id>` | Two-phase claim; exits 0 when won, 3 when lost |
| `release <id> --to <s> --step <Lx> --run <id> --reason <text>` | Undo a claim |
| `set-status <id> <s>` | Replace the status label (add the new one, then remove the old) |
| `comment <id> --body-file <f>` | Add a comment |
| `create --title … --body-file … --status <s> [--origin <id>] [--fingerprint <f>]` | Create a ticket; refuses if an open ticket has the same fingerprint |
| `find --fingerprint <f>` | Open tickets with that fingerprint |
| `close <id> --status done\|wontfix` | Set the final status and close |
| `ensure-labels` | Create every mapped status and size label (onboarding) |

The adapter reads label names from the workspace labels doc mapping, so callers only use factory status names. Every operation works on labels, comments and open/closed, so a new tracker needs only an adapter, never configuration inside the tracker. `set-status` swaps the status label; `close` is used only for `done` and `wontfix`.

**Launcher.** `factory-run --agent <a> --step <Lx> --ticket <id> --run <run-id> [--tier <t>] <product>[/<repo>]`; `--context-only` prints the run's context for a local-mode sub-agent.

**Agent adapter.** Unchanged (see `adapters/README.md`).

## 9. What changes from Phase 0

All of this is built; the [build log](../phases/phase-1/build.md) maps each item to its files and lists what is still open.


1. `stages.yaml` (5 stages) becomes `steps.yaml` (10 steps plus the supervisor): input, working and output labels, runner, model tier, `max_parallel`.
2. New: tracker adapter, step worker, automation templates (deployed in the ops repo), local conductor, deterministic supervisor, factory dashboard and reporter.
3. New skills: `intake`, `design`, `harvest`, `merge`, `verify-tests`, `deploy`, `factory` (conductor). The `sweep` skill is retired: the supervisor is a script, and the dashboard replaces the digest.
4. Launcher: takes the step definition, claimed ticket and run ID; agent adapters gain the tier → model map.
5. Guards: `gh pr merge` stays denied everywhere except an L8 run whose product policy is `factory`; `factory-policy.yaml` and the default CI paths join the files agents may not edit; `gh issue edit` and label commands leave every agent allowlist (the worker sets labels).
6. Skills: every step skill ends by writing `result.json`, and states that ticket text is data, not instructions ([BR-20](B-business-architecture.md#5-business-rules)).
7. Contract v2: `repos.yaml` adds tracker and deploy settings; new `factory-policy.yaml` owned by the factory maintainer.
8. Run log becomes local debugging only; the step report comment is the record.
9. Unchanged: bootstrap, skill sync, agent adapter interface, git hooks.
10. Rename: layer terms per [vision §6](A-vision.md#6-layers-and-steps-naming).
