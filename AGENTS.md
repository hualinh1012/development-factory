# Factory (L1)

This repo is the **factory**: the product-agnostic layer of an AI software factory. It holds guardrails, the delivery process, stage skills and tooling. It never holds product facts. Those live in a product **workspace** (L2) under `products/<name>-workspace/`, and code lives in the product's **repos** (L3) under `<workspace>/repos/<name>/`.

## Precedence

`L1 factory > L2 workspace > L3 repo`

- A lower layer may **add** or **tighten** a rule, never relax one.
- A workspace tightens a factory rule by stating the stricter value in its own `AGENTS.md` (for example "review → fix cycles per PR: 2"). Apply the stricter value. If a lower layer states a looser value, ignore it and say so in your output.
- Critical rules are also enforced mechanically (git hooks, agent hooks, branch protection). Never try to work around a guard; if one blocks you, stop and report.

## Finding the product's facts

1. Find the workspace: the nearest `repos.yaml` at or above your working directory.
2. Read the files the [workspace contract](contract/workspace-contract.md) guarantees:
   - `repos.yaml`: repos, branches, what each repo `owns`, `protected` paths, repo `commands`
   - the issue-tracker doc (how to read, label and comment on tickets)
   - the labels doc (which label string means each factory status)
   - the workspace `AGENTS.md` (product context, tightened rules)
3. Follow those docs for anything product-specific. Do not guess tracker commands or label names.

## Hard rules

- Never merge a PR. Never push to a repo's default branch. Never force-push. Never skip hooks (`--no-verify`).
- Never edit a path matched by a `protected` glob in `repos.yaml`; that work needs a human.
- Never commit secrets. Never read `.env*`, `*.pem` or `*.key` files.
- Act only through the tracker and git host; a human re-enters by changing a ticket or PR.

## Working rules

- `cd` into the target repo and check `git rev-parse --show-toplevel` before any git operation.
- Never modify files outside the ticket's target repo.
- Write or update tests for every behaviour change.
- Update the repo-local docs when commands or setup change.
- When a review finding recurs, propose a rule change through a PR to the layer that owns it (factory, workspace or repo).
- One fact, one place: link to the owning doc instead of restating it.

## Where things are

| Path | What |
|---|---|
| [`workflows/state-machine.md`](workflows/state-machine.md) | Ticket statuses and transitions |
| [`workflows/stages.md`](workflows/stages.md) | The five stages, what triggers each, what it may do |
| [`workflows/limits.md`](workflows/limits.md) | Loop caps and runtime limits |
| [`rules/`](rules/) | Definition of Ready, eligibility, PR checklist, review rubric |
| [`contract/workspace-contract.md`](contract/workspace-contract.md) | What every product workspace must provide |
| [`.agents/skills/`](.agents/skills/) | Skills (stage skills and engineering skills) |
| [`templates/`](templates/) | Ticket, PR, ADR, `repos.yaml` and a workspace skeleton |
| `bin/bootstrap.sh` | Build or update a product tree from its workspace URL |
| `bin/factory-run` | Start any supported agent in a product repo with all three layers loaded |
| `guards/`, `githooks/`, `adapters/` | Mechanical guardrails and per-agent wiring |

## Vocabulary

- **Task**: a kind of work the factory performs (triage, implement, review, feedback, sweep). In this repo a task is also called a *stage*.
- **Trigger**: the event that starts a run. **Run**: one execution of a stage. **Runner**: the disposable machine a run executes on.
- **Ticket tracker** and **git host**: where tickets and PRs live. Humans act there; runs never wait for a human.
