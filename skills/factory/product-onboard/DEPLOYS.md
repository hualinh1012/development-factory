# Fields and deploys

## What each field changes

Say this to the owner in their words when you ask about a field:

| Field | What it changes |
|---|---|
| `tracker` | Where the factory reads tickets and sets their status labels |
| `commands.test`, `commands.lint` | What implement and review runs (L5, L6) must pass before a PR goes up |
| `commands.e2e` | What L9 runs after merge (it runs `test` if this is unset) |
| `branch` | Where agents branch from, which branch their PRs target, and what L8 merges into and L9 tests |
| `release_branch` | Batched releases only: the branch the product deploys from. Only a person reaches it, by merging `branch` into it |
| `owns` | Which repo triage sends a ticket to. Irrelevant with one repo; skip it |
| `protected` | Paths agents can never edit, even when a ticket asks for it: a ticket that needs them goes to `ready-for-human`. CI config and `.factory/` are already protected for every product |
| `deploy.command` | The factory deploys a batch itself, only under a `factory` policy for L10 |
| `deploy.verify` | After a ticket is `deployed` (by the factory or by a person), L10 runs it: pass → `done`; fail → `rollback` if set, an incident ticket and `deploy-failed`. Without it, every deployed ticket ends in `needs-human` |
| `deploy.rollback` | Run when verify fails |
| catalog `enabled` | Whether the factory works on the product on this machine at all. Off: nothing runs, nothing is claimed |

## Deploys

`deploy` is a block in `repos.yaml` holding shell commands that run from the workspace root. It is not a label. Pick by how the product deploys today:

- **CI/CD or a pipeline behind a person's approval** (most products): set only `deploy.verify`. Check that the deploy run succeeded (`gh run list --workflow <deploy workflow> --branch <default> -L 1 --json status,conclusion`), and add a cheap health check of the live product (`curl -fsS <url>`). Leave rollback to the person when it means choosing a commit and approving it.
- **A command the factory could run**: set `command`, `verify` and `rollback`. They only run if the maintainer's policy sets L10 to `factory`.
- **Not deployed yet**: leave out `deploy`, and say in the hand-over that tickets will stop at `needs-human` until a verify exists.

Commands for repos with no code yet come from the product's conventions doc. Mark them in a comment as pending scaffolding, and suggest that the first tickets scaffold each repo.
