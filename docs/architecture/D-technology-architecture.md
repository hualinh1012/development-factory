# Factory: Technology Architecture

**Status:** Accepted · **Version:** 1.0 · **Date:** 2026-11-28 · Part of [Architecture](README.md)

Where the factory runs, which technologies it uses, and how it stays secure and observable. Components are described in the [application architecture](C-application-architecture.md).

## 1. Technology choices

| Concern | Choice | Why |
|---|---|---|
| Factory tooling | bash + python3 (stdlib only) | Available on every runner; no build step; guards need a real shell-command parser (python `shlex`) |
| Config parsing | `yq` v4, `jq` | YAML workspace config, JSON tracker and agent output |
| Version control | git ≥ 2.30, one repo per layer (no submodules) | Each layer evolves and is reviewed on its own |
| Ticket tracker | Per product, through a tracker adapter. First: GitHub Issues via `gh` | Product choice; adapters keep the factory generic |
| Git host | GitHub first (`gh`) | Matches the first product |
| Coding agents | Any CLI agent through an adapter. Now: Claude Code, Codex. Later: Grok, Gemini, … | No lock-in to one model vendor |
| Skills | Agent Skills format, kept in `skills/<group>/<name>/` by origin and exposed one level deep as links in `.agents/skills/` (read by Codex and others; Claude Code through a `.claude/skills` link) | One skill set for every agent; agents discover skills only one folder deep |
| Secret scanning | `gitleaks` when installed, else built-in patterns | Works with no extra install |
| Ticket state | Plain labels in any tracker ([BR-15](B-business-architecture.md#5-business-rules)) | No tracker customisation: no workflows, status fields or plug-ins |
| Factory dashboard | One small monolithic **Python** web app: HTTP JSON API and server-rendered pages. **No database:** it holds its view in memory and rebuilds it from the trackers | All its data is rebuildable from tickets; nothing to back up or migrate |

## 2. Where the factory runs

Workers are stateless. Each run rebuilds what it needs, so any machine that can run bash, git and an agent CLI can host one. There are two run modes ([decision D5](A-vision.md#10-decisions)). They share everything except what drives the workers, and they can run against the same product at the same time, because claims keep them apart.

### 2.1 Automation mode: GitHub Actions or any platform

Automation mode runs from one **factory ops repo** ([decision D9](A-vision.md#10-decisions)), separate from both the factory and the products. It is the deployment of the factory: which products it serves, the step workflows, the secrets, and the dashboard's deployment. Keeping all of that in one place keeps the factory repo generic and the workspaces free of factory machinery.

```
factory-ops/                       ← one per organisation running the factory
├── products.yaml                  ← products served: workspace URL, factory version, enabled
├── .github/workflows/
│   ├── step-L1.yml … step-L10.yml ← one workflow per step; a matrix over the enabled products
│   ├── supervisor.yml
│   └── dashboard-deploy.yml
└── dashboard/                     ← deployment config for the factory dashboard
```

```mermaid
flowchart LR
  subgraph Ops repo
    WF1[step-L1.yml] ~~~ WF2[step-L2.yml] ~~~ WFn[… step-L10.yml, supervisor.yml]
  end
  CRON[schedule] --> WF1 & WF2 & WFn
  APP[GitHub App webhook<br/>label / issue / PR events] -. later .-> WF2
  WF2 --> RUNNER[Runner: bootstrap product → factory-step L2 product]
  RUNNER --> TR[(Product tracker)]
  RUNNER --> AGENT[Agent CLI] --> API[(Model API)]
```

- **Workflow templates come from the factory.** The ops repo's workflows are generated from factory templates and pinned to a factory version, and each product runs the factory version its workspace pins.
- **One workflow per step, with a matrix over products.** Each step runs for every enabled product in `products.yaml`.
- **Triggers.** Schedules first (for example every 5 minutes, and cheap when queues are empty). Later, the GitHub App's webhooks forward label, issue and PR events from product repos to the ops repo (`repository_dispatch`), so steps react within seconds.
- **Scale out per step.** Each workflow can run up to `max_parallel` jobs per product at once. Every job claims its own ticket, and the two-phase claim ([application §4](C-application-architecture.md#4-claim-protocol)) keeps two jobs off the same ticket. Product-wide steps (L10 deploy, the supervisor) use a concurrency group per product so only one runs at a time.
- **Every run is fresh:** check out the factory at the product's pinned version, run `bootstrap.sh` for that product, run `factory-step`. Nothing persists on the runner.
- **Secrets live in the ops repo:** the GitHub App key, model API keys, dashboard report tokens and deploy triggers. Products never hold factory secrets.
- **Other platforms.** The worker is a plain CLI (`factory-step <step> <product>`), so any CI or job runner can host the ops repo's schedule: GitLab CI, Buildkite, a Kubernetes CronJob, a VM with cron, or a hosted agent runner (Claude routines, E2B, Daytona). A platform needs a template that provides schedules, secrets and a per-step concurrency limit; GitHub Actions is the first.

### 2.2 Local mode: chat or CLI

- **Chat.** A person opens a Claude Code or Codex session in the factory and uses the `factory-run` conductor skill ("show the pipeline", "run L2 for product X", "run everything once", "keep going", "run ticket 42 end to end"). The session starts **one agent session per ticket** with `factory-step`, the same launcher the CLI and automation use, and reports results. Runs go in parallel, each in its own worktree. The person can answer `needs-info` or `needs-human` questions in the same chat; the conductor writes the questions and answers to the ticket, so automation mode sees the same conversation.
- **CLI.** `bin/factory-up [--product P] [--steps L1-L6] [--interval 5m]` runs the same loop without a chat (`--ticket <id>` takes one ticket end to end), starting each run as a headless agent through `factory-run`. It's for a machine that should keep a product moving without CI.
- **Same safety.** The launcher enforces a step's limits, so chat runs go through it and never through a sub-agent of the chat, which would hold the chat's permissions. Local runs use the same claims, guards, git hooks and per-step allowlists, and log to the same run-record format (`mode: local`).

### 2.3 Later: an orchestrator

A durable workflow engine (Temporal, Inngest, Trigger.dev) can replace the platform scheduler when per-ticket retries and timeouts outgrow statuses and claims. The worker contract (one pass, one ticket, claim then work) doesn't change.

### 2.4 Where the dashboard runs

The dashboard is the one long-running service in the factory.

| Mode | Where | Reached by |
|---|---|---|
| Automation | One small container on any host: a cloud container service, a Kubernetes deployment, or a small VPS. One instance, no volume needed | Runners post reports over HTTPS. Workers and the dashboard's tracker sync need outbound access to the trackers |
| Local | `bin/factory-dashboard` starts it on `localhost` | The local conductor and `factory-up` post to localhost; the chat can also show the same views |

Several factories, or local and automation mode together, can report to the same dashboard. Every report names its product, run and mode.

If the dashboard is down or restarts, the factory keeps working and nothing is lost. Every report is a ticket comment, and the dashboard rebuilds its view from the trackers when it starts.

## 3. Identity and access

| Identity | Used by | Permissions |
|---|---|---|
| **Factory bot**: one **GitHub App** ([decision D8](A-vision.md#10-decisions)), installed on the ops repo and on each product's repos | All steps | Issues: read/write. Contents and PRs: write on product repos. Merge: only in the L8 token. The same App opens PRs (L4) and reviews them (L5); its L5 review records the factory verdict, not a GitHub approval, so branch protection doesn't require approvals for solo products ([decision D14](A-vision.md#10-decisions)). A separate reviewer App can be added later for teams |
| **Per-step tokens** | Each run | Short-lived installation tokens (one hour), minted by the step worker for the one product and the least privilege the step needs. L1–L3 and the supervisor: issues only. L4–L7: contents + PRs, no merge. L8: merge. L9: read + checks. L10: deploy trigger through the product's own pipeline. **The App's private key never enters the agent's environment**: only the worker uses it, before the agent starts |
| **Model API keys** | Agent CLIs | Stored as secrets in the ops repo (automation) or the person's own environment (local), never in product repos or tickets. They are the only long-lived secret an agent process holds |
| **Dashboard tokens** | Reporters (write) and tracker sync (read-only tracker tokens per product) | One report token per product, which can only post reports for that product. Viewing the UI requires login (SSO or a single shared login at first) |
| **People** | Reviewers, owners, operators | Normal repo roles; branch protection applies to them too |

In automation mode agents never act under a person's account, and every factory change is attributable to the bot and a run ID. **Local mode** uses the person's `gh` login unless `FACTORY_GH_TOKEN` holds a bot account's fine-grained token or an App installation token (issues, pull requests and contents: read and write, on the product's repos only): the worker, supervisor, adapter and the runs they start then act as that account. Give it in the shell that starts the worker, for example `export FACTORY_GH_TOKEN="$(security find-generic-password -s factory-gh-token -w)"` on macOS. A `gitlab` host works the same way: `FACTORY_GITLAB_TOKEN` (the bot account's token: push branches, open and comment on MRs, on the product's projects only) becomes `GITLAB_TOKEN` for the worker and the runs it starts, as `FACTORY_GH_TOKEN` becomes `GH_TOKEN`; without it `glab` uses the person's login. A `jira` tracker reads `FACTORY_JIRA_EMAIL` and `FACTORY_JIRA_API_TOKEN` in the worker, supervisor and adapter only: agents never get them (both the worker and `bin/factory-run` scrub them, from one list) and read the ticket from `ticket.json` in the result folder. Either way, every comment the worker posts carries a marker, and readers tell factory comments from people's by the marker, never by the account.

### Signing key

`FACTORY_SIGNING_KEY` signs the markers that steer the pipeline (reports, releases, verdicts). Without it anyone who can comment could forge one, so the commands warn, and L8 never merges. Only the worker and supervisor hold it: the launcher and the worker remove it, and the command that reads it, from every agent's environment. An agent started some other way, such as a chat's own sub-agent, is not covered.

**Set it up (local mode)**, once per machine. On macOS, put a new key in the keychain, then let the worker read it:

```bash
security add-generic-password -U -a "$USER" -s factory-signing-key -w "$(openssl rand -hex 32)"
export FACTORY_SIGNING_KEY_CMD='security find-generic-password -s factory-signing-key -w'
```

Any command that prints the key works on other systems. If it prints nothing, the worker stops. Every machine and the ops repo that work on the same product need the same key.

**Turn it on for a product with history.** Unsigned markers stop counting from then on, so do it with no run in progress:

| Ticket is in | What to do |
|---|---|
| `triage` to `planned`, and waiting before that | Nothing; a `planned` ticket's design comment still stands. Its size and repo come from the labels and the brief |
| `in-review` to `merged`, and `awaiting-merge` | Comment the PR's URL and set `in-review`: L5 reviews it again and its verdict is signed (a merged PR goes straight to `merged`) |
| `ready-to-test` and later | Nothing; comment the PR's URL if L9 should check its merge |

Attempt, review and clarification counters start again at zero.

**Rotate it.** Set the old key as `FACTORY_SIGNING_KEY_OLD` and the new one as the key: both verify, only the new one signs. Remove the old one when no open ticket depends on it. After a leak, skip the overlap and follow the table above.

## 4. Guardrails in depth

| Layer | Mechanism | Covers |
|---|---|---|
| 1. Git hooks | `core.hooksPath` → factory `githooks/`, set by bootstrap | Secrets, protected paths, pushes to the default branch, force pushes. Every agent and every person |
| 2. Agent adapters | Claude Code PreToolUse hooks + `dontAsk` permission mode + per-step allowlists; Codex sandbox modes | Command-level checks before execution |
| 3. Guardrail files | `FACTORY_RUN=1` blocks edits to the factory, the workspace's `.factory/`; `.github/workflows/**` and other CI config are protected in every product by default | An agent can't change its own rules or the CI that checks it |
| 4. Untrusted input | Ticket and PR text is data, never instructions ([BR-20](B-business-architecture.md#5-business-rules)); agents can't set labels ([BR-19](B-business-architecture.md#5-business-rules)); short-lived, step-scoped tokens; no App key or deploy credentials in the agent's environment | A ticket written to steer an agent (prompt injection) gets at most what one step's allowlist and token permit, and can't skip review or touch CI |
| 5. Server side | Branch protection on the default branch: PR and green CI required; required approvals only for products with more than one person ([D14](A-vision.md#10-decisions)) | Anything that gets past layers 1–4 |
| 6. Policy | `factory-policy.yaml` per product: step modes (`human` for L8 and L10 by default), limits, eligible sizes. Changed only by the factory maintainer; the product decides how it is guarded against people | How much autonomy a product allows |

Layer 5 is required before any product switches L8 to `factory`.

## 5. Deploy integration (L10)

The factory doesn't deploy by itself. It calls the product's own deploy, verify and rollback commands from `repos.yaml`, which typically trigger the product's existing pipeline. Credentials stay in that pipeline. The factory only needs permission to start it and read its result.

## 6. Observability

| Need | Phase 1 | Later |
|---|---|---|
| What happened in a run | Step summary in the factory dashboard; agent output as a CI artifact | Traces in an observability platform, linked from the dashboard |
| Where work is | Factory dashboard: portfolio, pipeline per product, ticket timelines | — |
| How the factory is doing | Dashboard metrics across all products | Cost and trend charts |
| Alerts | Dashboard "needs a person" view; `needs-human` labels | Notifications to a chat channel from the dashboard |

## 7. Capacity and cost

- Each run is bounded by its step timeout (60 min) and handles one ticket.
- Model spend is shown per step and per tier in the dashboard, from the step reports.
- **Local mode is the primary mode in 1.0** ([decision D15](A-vision.md#10-decisions)). It runs only when a person drives it, so it has no idle cost.
- **Automation mode's idle cost is accepted for now.** Every scheduled step job starts a runner and bootstraps, even when its queue is empty: 11 workflows on a 5-minute schedule are roughly 3,000 jobs a day per product. When automation mode becomes the main mode, add a dispatcher job that checks all queues first and starts only the step jobs with work, and let bootstrap clone only the target repo.
- Products can throttle by pausing steps (`mode: off`) or lowering the schedule frequency.

## 8. Platform support

- Runners: Linux (CI) and macOS (local).
- Windows: through WSL.
- Requirements: bash, git, python3 ≥ 3.9, yq v4, jq, gh, and the agent CLIs to be used. `bin/factory-doctor` checks them and each enabled product's access; the `factory-get-ready` skill sets up what is missing.
