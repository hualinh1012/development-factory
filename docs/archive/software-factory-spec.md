# Software Factory — Specification (archived)

> **Archived 2026-11-28.** Superseded by the target architecture in [docs/architecture](../architecture/README.md). Kept for its history, risks table and reference projects; don't update it.

> **Status:** Draft v0.2 (aligned with the Phase 0 design)
> **Date:** 2026-11-28
> **Scope:** Architecture, repository layout, workflow, and guardrails for an AI-driven SDLC "software factory".

---

## 1. Goal

Automate the software delivery lifecycle with AI agents, from ticket to merged PR, while keeping humans accountable for specs and merge approval.

### 1.1 In scope
- Ticket intake and triage ("grill")
- Implementation (ticket → branch → draft PR)
- Automated review
- Feedback loop (review/PR comments → fixes)
- Periodic maintenance sweeps

### 1.2 Out of scope (v1)
- Autonomous merge to `main` without human approval
- Autonomous production deploys
- Large or architectural tickets (anything above size **S**)

### 1.3 Success metrics
| Metric | Target (initial) |
|---|---|
| % of eligible tickets producing a PR | ≥ 70% |
| % of agent PRs merged without human code edits | ≥ 50% |
| Median ticket-ready → PR-opened time | < 2 h |
| Revert rate of agent PRs | ≤ human baseline |
| Tickets hitting the review-loop cap | < 15% |

---

## 2. Principles

1. **Event-driven first, schedules second.** Status transitions fire stages. Schedules are only for sweeps.
2. **The tracker is the state machine.** Ticket status is the single source of truth for where work is.
3. **Ticket quality gates everything.** Vague tickets are sent back, never implemented.
4. **Humans own the final merge.** Agents draft, verify and explain. Humans approve.
5. **Inner layers may only tighten rules.** They can never loosen them.
6. **One fact, one place.** Link, don't duplicate.
7. **Start narrow, widen on evidence.** Expand eligibility only when the metrics support it.

---

## 3. Repository Architecture

Three layers, nested **on disk** but **independent git repos** (no submodules), assembled by a bootstrap script.

### 3.1 Layers

| Layer | Repo | Contains | Must NOT contain | Change rate |
|---|---|---|---|---|
| **L1 Factory** | `factory` | Guardrails, rules, SDLC workflows, stage skills, hooks, templates, bootstrap | Product names, product docs, code | Rare, versioned |
| **L2 Workspace** | `<product>-workspace` | Product docs, architecture, ADRs, glossary, cross-repo contracts, product skills, repo manifest | Application code | Medium |
| **L3 Repos** | `<product>-api`, `-web`, `-infra`, … | Code, build/test/run setup, lightweight repo-local docs | Cross-repo architecture | High |

### 3.2 On-disk layout

```
factory/                          ← repo L1 (cloned first)
├── AGENTS.md                     ← global guardrails + precedence rules (CLAUDE.md is a one-line @AGENTS.md shim)
├── .agents/skills/               ← all skills: adopted engineering skills + stage skills (triage, implement, review, feedback, sweep)
├── skills.lock.yaml              ← where each skill came from upstream, at which commit
├── guards/  githooks/            ← agent-neutral guardrails (see §5.1)
├── adapters/<agent>/             ← per-agent wiring (Claude Code, Codex, …)
├── contract/                     ← the workspace contract (§3.8)
├── rules/                        ← definition of ready, eligibility, PR checklist, review rubric
├── workflows/                    ← state machine, stages (stages.yaml), limits
├── templates/                    ← ticket, PR, ADR, repos.yaml, workspace skeleton
├── bin/                          ← bootstrap.sh, factory-run, sync-upstream-skills
└── products/                     ← gitignored by the factory; one folder per product
    └── <product>-workspace/      ← repo L2
        ├── AGENTS.md             ← product context, conventions, tightened rules
        ├── repos.yaml            ← manifest: repos, branches, ownership, protected paths
        ├── docs/agents/          ← issue-tracker and status-label docs (contract files)
        ├── docs/ …               ← architecture, ADRs, specs, contracts — found via AGENTS.md
        └── repos/                ← gitignored by the workspace
            ├── <product>-api/    (L3, own AGENTS.md)
            └── …
```

Worktrees for parallel agents are deferred to a later phase.

### 3.3 Context loading
Agents differ in how far up the folder tree they look for instructions (Claude Code reads every parent `CLAUDE.md`; Codex stops at the git root, and every L3 repo is its own git root). So no session relies on parent-folder discovery: every agent starts through `bin/factory-run --agent <name> <product>[/<repo>]`, which hands it the factory `AGENTS.md`, the workspace `AGENTS.md`, the contract docs and the skills folder explicitly, and wires in the guardrails. See `adapters/README.md`.

### 3.4 Rules for layer content
- **Genericity test for L1:** the factory must work on a second, unrelated product without edits. Product terms leaking into it is a bug.
- **Document placement:** a doc about one repo lives in that repo (L3). A doc that spans repos lives in the workspace (L2).
- **L3 docs stay short:** commands, quirks, "do not touch" zones. Agents spend most of their time here.

### 3.5 Precedence
```
L1 Factory  >  L2 Workspace  >  L3 Repo
```
- Lower layers may **add** constraints and never **relax** them.
- Critical rules are enforced mechanically (hooks, branch protection, token scopes), not only written down.

### 3.6 Versioning
- `factory` is released with semver tags.
- The workspace's `repos.yaml` pins the factory version: `factory_version: v1.4.0`.
- Factory changes roll out to one product first, then to the rest.

### 3.7 Manifest (`repos.yaml`) — example
The full schema (`contract_version`, `protected`, `commands`, `agents.*` path overrides) is defined once in `contract/workspace-contract.md`. URLs are HTTPS.
```yaml
contract_version: 1
factory_version: v1.0.0
product: acme
repos:
  - name: api
    url: https://github.com/acme/acme-api.git
    branch: main
    owns: [billing, auth, public-api]
  - name: web
    url: https://github.com/acme/acme-web.git
    branch: main
    owns: [ui, onboarding]
  - name: infra
    url: https://github.com/acme/acme-infra.git
    branch: main
    owns: [terraform, ci]
```
`owns` lets the triage stage route a ticket to the right repo.

### 3.8 Workspace contract
The factory reads product facts only from the files every workspace must provide: `repos.yaml`, `AGENTS.md` (+ `CLAUDE.md` shim), the issue-tracker doc and the status-label doc. The factory never hard-codes a tracker command or label name. `bin/bootstrap.sh` refuses a workspace that doesn't satisfy the contract. Details: `contract/workspace-contract.md`.

---

## 4. SDLC Workflow

### 4.1 State machine (ticket status)

Factory statuses (each workspace maps them to its own label strings; status labels are exclusive):
`triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `in-progress`, `in-review`, `changes-requested`, `approved`, `needs-human`, `wontfix`. Done = the ticket is closed by the merged PR.

```
triage ──unclear──▶ needs-info ──(reporter answers)──▶ triage
triage ──ready, eligible──▶ ready-for-agent ──▶ in-progress ──▶ in-review ──▶ approved ──(human merge)──▶ closed
triage ──ready, not eligible──▶ ready-for-human                    ▲            │
triage ──won't do──▶ wontfix                                        └─ changes-requested ◀┘   (max N loops, then → needs-human)
```

The owning definition is `workflows/state-machine.md`.

### 4.2 Stages

| # | Stage | Trigger | Input | Output | Next status |
|---|---|---|---|---|---|
| 1 | **Triage / Grill** | Ticket created or updated in `triage` | Ticket, workspace docs, `repos.yaml` | Questions **or** an enriched ticket (acceptance criteria, target repo(s), size, plan) | `needs-info` / `ready-for-agent` / `ready-for-human` / `needs-human` |
| 2 | **Implement** | Status → `ready-for-agent` | Enriched ticket | Branch + draft PR linked to the ticket | `in-review` |
| 3 | **Review** | PR opened or updated | Diff, ticket, review rubric | Review comments + verdict | `approved` / `changes-requested` |
| 4 | **Feedback** | `changes-requested` or human PR comment | Review comments | New commits on the same branch | `in-review` |
| 5 | **Sweep** | **Schedule** (nightly) | All open tickets/PRs | Restart stuck work, close stale PRs, daily digest, metrics | — |

### 4.3 Eligibility for automation (v1)
A ticket is set to `ready-for-agent` (the agent gate; there is no separate `agent-ok` label) only if **all** of the following hold:
- It passes the Definition of Ready (§4.4)
- Size ≤ **S**
- It touches ≤ 1 repo (multi-repo tickets are split at triage)
- It does not touch `protected` paths from `repos.yaml` (typically migrations, auth, billing, infra prod); those go to `ready-for-human`

### 4.4 Definition of Ready (enforced by triage)
- [ ] Clear problem statement
- [ ] Testable acceptance criteria
- [ ] Target repo identified
- [ ] Size estimated
- [ ] No open questions
- [ ] Links to relevant docs/ADRs/contracts

### 4.5 Loop and failure limits
| Limit | Value | On breach |
|---|---|---|
| Review → fix cycles per PR | 3 | → `needs-human` |
| Implement attempts per ticket | 2 | → `needs-human` |
| CI-fix attempts per push | 2 | → `needs-human` |
| Max agent runtime per stage | 60 min | Abort, comment on ticket |

### 4.6 Cross-repo tickets
- Default: **triage splits** the ticket into per-repo child tickets with explicit ordering.
- If it can't be split: one PR per repo, cross-linked, merged in the order set by the contract owner.

---

## 5. Guardrails

### 5.1 Hard (mechanically enforced)
Enforcement must not depend on any one agent's hook system, so it is layered:
1. **Git hooks (universal):** `bootstrap.sh` points every product repo's `core.hooksPath` at the factory's `githooks/`. `pre-commit` blocks likely secrets and edits to `protected` paths; `pre-push` blocks pushes to the default branch and force pushes. They apply to every agent and to humans.
2. **Agent adapters:** where an agent supports pre-tool hooks (Claude Code), the same `guards/` scripts run before each command, plus deny rules for destructive commands and secret files; per-stage allowlists come from `workflows/stages.yaml`.
3. **Server side:** branch protection on `main` (PR, CI and human approval required), scoped tokens per stage (the triage token cannot push code), and a **dedicated bot identity** instead of a human's account.

### 5.2 Soft (written in CLAUDE.md / rules)
- Always `cd` into the target repo and check `git rev-parse --show-toplevel` before any git operation
- Never modify files outside the ticket's target repo
- Write/update tests for every behaviour change
- Update the repo-local docs when commands or setup change
- Feed recurring review findings back into rules/CLAUDE.md through a PR to the relevant layer

### 5.3 Human checkpoints
- Approving specs for anything above size S
- Merging all PRs
- Any change to `factory` rules
- Every ticket in `needs-human`

---

## 6. Tooling

### 6.1 Ticket tracker (pick one)
| Option | Notes |
|---|---|
| Linear | Native agent delegation, Claude Code / Codex sessions, Loops for automation |
| Jira | Rovo Dev for ticket → draft PR |
| GitHub Issues | Copilot coding agent picks up issues → PR |

### 6.2 Agent execution
The factory is agent-neutral: `bin/factory-run --agent <name>` starts any supported coding agent (Claude Code and Codex in Phase 0; others by adding `adapters/<name>/`). Runs can be triggered from:

| Option | Use for |
|---|---|
| Claude Code scheduled tasks (routines) | Schedule / API / GitHub-event triggers on managed cloud; good for triage, review, sweeps. Research preview — expect changes. |
| GitHub Actions + `bin/factory-run --stage …` (headless) | Repo-adjacent stages, full control, cheap, any agent |
| Tracker-native agents | Implementation, with the least glue code |

### 6.3 Orchestration (add only when needed)
- Durable workflow engines: Temporal, Inngest, Trigger.dev, for per-ticket state, retries and timeouts
- Open-source factory runners for reference: Mastra Factory, warpdotdev/oz-for-oss, Nomafin/factory, launchdarkly-labs/small-factory

### 6.4 Reference projects
| Layer | Projects |
|---|---|
| Workspace / multi-repo | agentteamland/workspace, chevp-workflow, Mars, makieali/claude-code-engineer (`workspace-init`) |
| Factory / governance | Priivacy-ai/spec-kitty, disler/super-simple-software-factory, ai-sdlc-framework/ai-sdlc, github/spec-kit, jpstone/spec-guard |

### 6.5 Recommended starting stack
- **Tracker:** Linear (or the team's existing tracker)
- **Implement:** native tracker → coding-agent delegation
- **Triage, review, sweep:** Claude Code scheduled tasks with API/GitHub triggers
- **Bootstrap:** custom `bootstrap.sh` + `repos.yaml` (Mars/agentteamland style)
- **Orchestrator:** none at first; add one when per-ticket state management becomes painful

---

## 7. Runtime Requirements

- **Every cloud run must rebuild the tree.** Step 1 of every stage: clone `factory@<pinned>` → run `bootstrap.sh` → `cd` into the target repo. Never clone only the L3 repo.
- Each run is isolated (fresh sandbox or worktree).
- Every run logs: ticket ID, stage, factory version, model, duration, outcome. These logs feed the sweep metrics.

---

## 8. Risks & Mitigations

| Risk | Mitigation |
|---|---|
| Vague tickets → plausible but wrong PRs | Strict Definition of Ready; triage sends tickets back |
| Human review becomes the bottleneck | AI pre-review; small PRs; size cap |
| Agent ↔ agent loops that never end | Loop caps → `needs-human` |
| Context drift / duplicated docs | One-fact-one-place rule; doc placement rule |
| A factory change breaks all products | Semver + pinning + staged rollout |
| Cloud run loses parent context | Mandatory bootstrap step |
| Agent commits to the wrong repo | Repo check before git operations; scoped tokens |
| Audit confusion (agent acts as a human) | Dedicated bot identity |
| Cost blow-up | Per-stage runtime limits; sweep reports spend |

---

## 9. Rollout Plan

| Phase | Scope | Exit criterion |
|---|---|---|
| **0. Scaffold** | Create factory + workspace repos, bootstrap, manifest, CLAUDE.md at each layer | One agent session loads all 3 layers correctly |
| **1. Triage only** | Triage/grill on all new tickets, human implements | ≥ 80% of triage outputs rated useful |
| **2. Implement small** | `ready-for-agent` + size XS/S, one repo | ≥ 50% of agent PRs merged without human code edits |
| **3. Review + feedback** | AI review on all PRs; feedback loop on agent PRs | Loop-cap breaches < 15% |
| **4. Sweeps + metrics** | Nightly sweep, dashboard | Metrics in §1.3 tracked weekly |
| **5. Widen** | More repos, size M, multi-repo split | Based on metrics |

---

## 10. Open Questions

- [x] Which tracker: per product, recorded in its workspace's issue-tracker doc (first product: GitHub Issues)
- [ ] Bot identity: GitHub App or machine user?
- [ ] Where do run logs and metrics live?
- [x] Use worktrees for parallel agents from day one, or later? — later
- [ ] Who owns `factory` changes and reviews them?
- [ ] Which areas are protected and permanently off-limits to agents?
