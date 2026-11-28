# Stages

Each stage is a **task** the factory runs. What a run may do (working directory, editing, allowed commands, timeout) is defined once in [stages.yaml](stages.yaml); `bin/factory-run` passes it to the agent adapter.

| # | Stage | Trigger | Reads | Produces | Next status | Skill |
|---|---|---|---|---|---|---|
| 1 | **Triage** | Ticket created, or updated while in `triage` | Ticket, workspace docs, `repos.yaml` | Questions, **or** an enriched ticket (acceptance criteria, target repo, size, plan) | `needs-info` / `ready-for-agent` / `ready-for-human` / `needs-human` / `wontfix` | `triage` |
| 2 | **Implement** | Status → `ready-for-agent` | Enriched ticket | Branch + draft PR linked to the ticket | `in-progress` → `in-review` | `implement` (+ `tdd`, `pr`) |
| 3 | **Review** | PR opened or updated | Diff, ticket, [review rubric](../rules/review-rubric.md) | Review comments + verdict | `approved` / `changes-requested` | `code-review` |
| 4 | **Feedback** | `changes-requested`, or a human PR comment | Review and PR comments | New commits on the same branch | `in-review` | `feedback` |
| 5 | **Sweep** | Schedule (nightly) | All open tickets and PRs | Nudges stuck work, closes stale PRs, daily digest, metrics | — | `sweep` |

## Rules for every run

- Start from a rebuilt tree: `bin/bootstrap.sh <workspace-url>` then `bin/factory-run` (never clone only the code repo).
- One run, one ticket, one target repo.
- Respect [limits.md](limits.md) and leave the counting markers it describes.
- Every run is logged by `bin/factory-run` to `runs/<date>.jsonl` (ticket, stage, product, agent, model, factory version, duration, outcome).

## Cross-repo tickets

Triage splits a ticket that touches several repos into per-repo child tickets with an explicit order. If it cannot be split, there is one PR per repo, cross-linked, merged in the order the contract owner sets.
