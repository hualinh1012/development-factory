# Software Factory — Specification

> **Status:** Draft v0.1
> **Date:** 2026-11-27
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
├── CLAUDE.md                     ← global guardrails + precedence rules
├── .claude/
│   ├── skills/                   ← triage, implement, review, feedback, sweep
│   ├── agents/
│   └── settings.json             ← permissions, deny rules, hooks
├── rules/                        ← definition of ready, PR checklist, review rubric
├── workflows/                    ← stage definitions, state machine, loop caps
├── templates/                    ← ticket, PR, ADR templates
├── bootstrap.sh                  ← clones workspace + repos per manifest
└── workspace/                    ← repo L2 (gitignored by factory)
    ├── CLAUDE.md                 ← product context, conventions
    ├── repos.yaml                ← manifest: repos, branches, ownership
    ├── docs/
    ├── architecture/
    ├── adr/
    ├── contracts/                ← API/event contracts between services
    ├── .claude/skills/           ← product-specific skills
    └── repos/                    ← gitignored by workspace
        ├── api/   (L3, own CLAUDE.md)
        ├── web/   (L3)
        └── infra/ (L3)
```

Optional: `workspace/worktrees/<branch>/<repo>/` for parallel agents, so each works in an isolated git worktree.

### 3.3 Context loading
An agent running in `factory/workspace/repos/api` loads `CLAUDE.md` from the current directory and every parent directory. This gives it the factory guardrails, the product context and the repo notes without any copying.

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
- `workspace/repos.yaml` pins the factory version: `factory_version: v1.4.0`.
- Factory changes roll out to one product first, then to the rest.

### 3.7 Manifest (`repos.yaml`) — example
```yaml
factory_version: v1.0.0
product: acme
repos:
  - name: api
    url: git@github.com:acme/acme-api.git
    branch: main
    owns: [billing, auth, public-api]
  - name: web
    url: git@github.com:acme/acme-web.git
    branch: main
    owns: [ui, onboarding]
  - name: infra
    url: git@github.com:acme/acme-infra.git
    branch: main
    owns: [terraform, ci]
```
`owns` lets the triage stage route a ticket to the right repo.

---

## 4. SDLC Workflow

### 4.1 State machine (ticket status)

```
          ┌──────────────┐
 created →│   Triage     │── unclear ──→ Needs Info ──(human updates)──┐
          └──────┬───────┘                                             │
                 │ ready                                    ←──────────┘
                 ▼
             Ready ──→ In Progress ──→ In Review ──→ Approved ──(human merge)──→ Done
                           ▲               │
                           └── Changes ────┘   (max N loops, then → Needs Human)
                               Requested
```

### 4.2 Stages

| # | Stage | Trigger | Input | Output | Next status |
|---|---|---|---|---|---|
| 1 | **Triage / Grill** | Ticket created or updated in `Triage` | Ticket, workspace docs, `repos.yaml` | Questions **or** an enriched ticket (acceptance criteria, target repo(s), size, plan) | `Needs Info` / `Ready` / `Needs Human` |
| 2 | **Implement** | Status → `Ready` + eligible label/size | Enriched ticket | Branch + draft PR linked to the ticket | `In Review` |
| 3 | **Review** | PR opened or updated | Diff, ticket, review rubric | Review comments + verdict | `Approved` / `Changes Requested` |
| 4 | **Feedback** | `Changes Requested` or human PR comment | Review comments | New commits on the same branch/session | `In Review` |
| 5 | **Sweep** | **Schedule** (nightly) | All open tickets/PRs | Restart stuck work, close stale PRs, daily digest, metrics | — |

### 4.3 Eligibility for automation (v1)
A ticket is auto-implemented only if **all** of the following hold:
- It passes the Definition of Ready (§4.4)
- Size ≤ **S**
- It has the label `agent-ok`
- It touches ≤ 1 repo (multi-repo tickets are split at triage)
- It does not touch protected areas (migrations, auth, billing, infra prod), unless a human approves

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
| Review → fix cycles per PR | 3 | → `Needs Human` |
| Implement attempts per ticket | 2 | → `Needs Human` |
| CI-fix attempts per push | 2 | → `Needs Human` |
| Max agent runtime per stage | 60 min | Abort, comment on ticket |

### 4.6 Cross-repo tickets
- Default: **triage splits** the ticket into per-repo child tickets with explicit ordering.
- If it can't be split: one PR per repo, cross-linked, merged in the order set by the contract owner.

---

## 5. Guardrails

### 5.1 Hard (mechanically enforced)
- Branch protection on `main`: PR required, CI required, human approval required
- Agents cannot force-push, push to `main`, or merge
- Secret scanning hook blocks commits containing credentials
- Deny rules for destructive commands in `.claude/settings.json`
- Scoped tokens per stage (the triage token cannot push code)
- Agents act as a **dedicated bot identity**, not a human's account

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
- Every ticket in `Needs Human`

---

## 6. Tooling

### 6.1 Ticket tracker (pick one)
| Option | Notes |
|---|---|
| Linear | Native agent delegation, Claude Code / Codex sessions, Loops for automation |
| Jira | Rovo Dev for ticket → draft PR |
| GitHub Issues | Copilot coding agent picks up issues → PR |

### 6.2 Agent execution
| Option | Use for |
|---|---|
| Claude Code scheduled tasks (routines) | Schedule / API / GitHub-event triggers on managed cloud; good for triage, review, sweeps. Research preview — expect changes. |
| GitHub Actions + headless Claude Code (`claude -p`) | Repo-adjacent stages, full control, cheap |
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
| Agent ↔ agent loops that never end | Loop caps → `Needs Human` |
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
| **2. Implement small** | `agent-ok` + size XS/S, one repo | ≥ 50% of agent PRs merged without human code edits |
| **3. Review + feedback** | AI review on all PRs; feedback loop on agent PRs | Loop-cap breaches < 15% |
| **4. Sweeps + metrics** | Nightly sweep, dashboard | Metrics in §1.3 tracked weekly |
| **5. Widen** | More repos, size M, multi-repo split | Based on metrics |

---

## 10. Open Questions

- [ ] Which tracker: Linear, Jira or GitHub Issues?
- [ ] Bot identity: GitHub App or machine user?
- [ ] Where do run logs and metrics live?
- [ ] Use worktrees for parallel agents from day one, or later?
- [ ] Who owns `factory` changes and reviews them?
- [ ] Which areas are protected and permanently off-limits to agents?
