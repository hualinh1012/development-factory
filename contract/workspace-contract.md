# Workspace contract (v2)

Everything the factory needs to know about a product lives in one folder, `.factory/`, in the workspace root. The factory reads it instead of hard-coding anything about a product. **A product without `.factory/` is not onboarded**: every command says so and leaves it alone.

| Path | Purpose |
|---|---|
| `.factory/repos.yaml` | Machine-readable product facts (schema below) |
| `.factory/factory-policy.yaml` | v2: the factory's autonomy for this product. The factory maintainer's only |
| `.factory/AGENTS.md` | The product map: links to the product's own docs for its git flow, workflows, docs, architecture and rules, which stay the source of truth; may tighten factory rules. Sections as in [the skeleton](../templates/workspace-skeleton/.factory/AGENTS.md); `map_gaps` in `bin/lib/contract.sh` lists what is missing |
| `.factory/issue-tracker.md` | How to read, list and label tickets in this product's tracker |
| `.factory/labels.md` | Which label string this product uses for each factory status (table below) |

The product needs nothing about the factory outside that folder, and it decides whether to commit `.factory/` or ignore it. The factory never checks which. Runs read the folder from the product's main checkout, so an ignored one works in run worktrees too; a fresh clone of a product that ignores it (an automation runner, another machine) is simply not onboarded there. The product's own `AGENTS.md`, `CODEOWNERS`, docs and `docs/product/` (brief, baseline, target, roadmap) stay where they are and belong to the product.

## What the factory writes in a product

The factory writes about itself only in `.factory/`. Elsewhere in the product it writes no factory files, never mentions the factory in the product's docs, and never edits the product's `AGENTS.md`, `CLAUDE.md`, `docs/agents/`, `CODEOWNERS`, `.gitignore` or CI for the factory's sake. When a product file tells agents to do what the factory forbids, the map lists it under "Product files the factory overrides", and the owner decides whether to change their file.

These are not writes about the factory:

- ticket work: the code and docs a ticket asks for (L4–L8), and the product docs the product skills write about the product in `docs/product/`
- git settings that stay on one machine: `core.hooksPath` and `.git/info/exclude`
- on the owner's yes only: one `.factory/` line in `.gitignore`, and [moving an old layout to `.factory/`](#moving-a-workspace-to-factory) after the owner has seen each move

`outside_factory_changes <ws_dir>` in `bin/lib/contract.sh` lists every uncommitted change outside `.factory/` in the workspace and its repos.

`contract_version` is the schema of `repos.yaml`. Contract v1 (no `tracker`, no policy) is still accepted by `bin/bootstrap.sh` and `bin/factory-run`; the pull pipeline (step worker, supervisor, dashboard) needs v2. The two docs can live elsewhere with `agents.issue_tracker` and `agents.labels` in `repos.yaml` (relative to the workspace root).

## `repos.yaml`

```yaml
contract_version: 2            # required; 1 or 2 (this document describes 2)
factory_version: v0.1.0        # required; the factory tag this product runs on
product: example               # required; short product name
tracker:                       # v2, required: how the tracker adapter reaches the tracker
  type: github                 # github | local | jira
  repo: example/example-workspace   # github: owner/name; local: `path:` (folder of JSON tickets)
  # site: https://example.atlassian.net   # jira: required, with project: EX (every query is scoped to it)
  intake: 'assignee:alice -label:epic'   # optional: narrows L1's queue only (github: search qualifiers; jira: JQL); not for local
  close: {}                    # optional: {} = a person closes tickets, the worker only labels; unset = done/wontfix close them
  board: {project: example/1, field: Status}   # optional, github: Projects board the status mirror writes to; not for local
deploy:                        # v2, optional: product-level deploy, verification and rollback (L10)
  command: "make deploy ENV=prod"
  verify: "make smoke ENV=prod"
  rollback: "make rollback ENV=prod"
agents:                        # optional path overrides
  issue_tracker: docs/agents/issue-tracker.md   # default: .factory/issue-tracker.md
  labels: docs/agents/triage-labels.md          # default: .factory/labels.md
protected:                     # optional; globs agents may not edit in any repo (added to the factory's CI defaults)
  - "**/migrations/**"
repos:                         # required; at least one
  - name: example-api          # required; folder under repos/ (letters, digits, . _ - only)
    url: https://github.com/example/example-api.git   # required; HTTPS preferred
    host: gitlab               # optional; github | gitlab; inferred from the URL's domain (github.com, gitlab.com), required on any other domain
    pr: {ready: person}        # optional; who un-drafts factory PRs: factory (default) | person
    path: .                    # optional; only "." : this repo is the workspace itself (single-repo product)
    branch: main               # required; the branch factory PRs target and L8 merges into
    release_branch: main       # optional; the branch the product deploys from, reached only by PRs from `branch` (see below)
    subtask_branch: parent     # optional; a subtask's PRs target its parent's branch instead (see below)
    owns: [billing, public-api]  # optional; areas this repo owns, used by triage to route tickets
    protected: ["internal/auth/**"]  # optional; repo-relative globs agents may not edit
    commands:                  # optional; checks step runs may execute here, as `bin/factory-check <name>` (chains are fine)
      test: "go test ./..."
      lint: "golangci-lint run"
      e2e: "make test-integration"   # v2: run by L9 after merge (else `test`)
```

Globs: `**` matches any number of path segments (including none), `*` matches within one segment.

## Branches

`branch` is where the factory works: L4 branches from it and opens its PRs against it, L8 merges into it, and L9 tests it. Keep the factory's checkout of each repo on `branch`.

A repo that sets `subtask_branch: parent` collects a parent ticket's subtasks on one branch, named after the parent's id (for example `TFH-12`). For a ticket with a parent, that branch takes the place of `branch` above: L4 branches from it, its PRs target it, L5 checks they do, L8 merges into it and L9 tests it. The worker creates it from the tip of `branch` the first time a subtask needs it. A person merges it into `branch`. Tickets without a parent still use `branch`. Only trackers that know parents fill it in (Jira subtasks).

A product that deploys in batches sets `release_branch` too (for example `branch: develop`, `release_branch: main`). A person merges `branch` into `release_branch` with a merge commit and deploys from there; `deploy.verify` checks the release branch. Nothing else lands on `release_branch`, so there are no release or hotfix branches and no merge back. The guards refuse a direct push to `branch`, `release_branch` and the remote's default branch.

## Single-repo products

A small product can skip the separate workspace: the code repo has the `.factory/` folder itself, and its one `repos` entry has `path: .`. It must be the only repo, and it needs no `repos/` folder. Bootstrap installs the factory git hooks in it, and runs work in its root. The workspace guardrail files are then off-limits to agents inside the code repo too, as are `.github/**` and `.gitignore`.

## Status labels

The labels doc maps every factory status to a label string in the product's tracker, as table rows of the form `` | `status` | `label` | ``, with an optional third column `` | `status` | `label` | Tracker status | `` (see below). In v2 all 31 statuses in the [state machine](../workflows/state-machine.md) must be mapped, plus the sizes; the [skeleton's labels doc](../templates/workspace-skeleton/.factory/labels.md) is a complete example with the factory defaults (each status's own name, except `triage` → `needs-triage`; sizes `size:XS` … `size:L`). Create the labels with `trackers/<type>/adapter --workspace <dir> ensure-labels`.

Status labels are exclusive, and only the factory's step worker sets them.

The optional third column counts as a tracker status only when its table header is named `Tracker status` (case-insensitive); under any other header (`Notes`, say) it is ignored. It names the product tracker's own status for that factory status (for example `In Progress`). The worker then mirrors it after the label swap: one way, best effort, never read back; labels stay the state. An empty or missing cell leaves the tracker's status alone, and two-column rows stay valid. Only `done` and `wontfix` may map to a status the tracker counts as closed (Jira's Done category): the factory reads that as a closed ticket, so the worker refuses such a mirror for any other status and reports it. A `local` tracker rejects a non-empty cell, `intake` and `board`.

## Workflow settings

`tracker.intake`, `tracker.close`, `tracker.board` and a repo's `pr.ready` are optional; unset, each keeps the factory's default behaviour. `intake` is a filter clause without `ORDER BY` (GitHub search qualifiers; Jira JQL, ANDed onto the L1 query) and narrows only L1's queue (tickets with no factory label). `close: {}` makes a person close tickets. On Jira, unset means a person closes. `board` locates the Projects board for the status mirror. `pr.ready: person` leaves un-drafting a repo's PRs to a person: it applies to L4 and to the human L8 hand-over (which then hands over a draft). Factory-mode L8 still un-drafts, because it merges.

### Credentials

Credentials come only from the environment of the shell that starts the worker; which variable holds what, and what agents see, is in [D §3](../docs/architecture/D-technology-architecture.md#3-identity-and-access).

## `factory-policy.yaml`

How much autonomy the factory has for this product ([business architecture §6](../docs/architecture/B-business-architecture.md#6-product-policy)). Only the factory maintainer changes it (BR-17), and agents can never edit it. An owner who commits `.factory/` can protect it with a `CODEOWNERS` line and branch protection; the factory neither adds nor requires them.

```yaml
policy_version: 1
steps:                         # omitted steps use the factory defaults in workflows/steps.yaml
  L8: {mode: human}            # factory | human | off; L8 and L10 default to human
  L10: {mode: human}
limits:                        # optional; may only be lower than workflows/steps.yaml `limits`
  review_cycles: 2
eligible_sizes: [XS, S]        # subset of XS, S
models:                        # optional per-step model overrides
  L5: {tier: large}
  L4: {by_complexity: {low: small, medium: medium, high: large}}
  L2: {pin: {claude: sonnet}}  # a specific model for one agent
```

## Product catalog

`products/catalog.yaml` is machine-local and git-ignored: it says which onboarded products the factory works on, on this machine. It is opt-in. A product missing from it, or with `enabled: false`, is left alone by the supervisor, the step worker, `bin/factory-up` and the dashboard, and `bin/factory-run --step` refuses it; with no catalog at all, nothing is enabled. A run claimed before a product was disabled can still be completed or released. Change the flag with `bin/factory-catalog enable|disable <product>`; `bin/factory-catalog list` shows every product. [`products/AGENTS.md`](../products/AGENTS.md), committed, tells agents how the folder works.

```yaml
catalog_version: 1
products:
  example:              # the folder name under products/
    enabled: true
    note: "optional, free text"
```

## Setting up a new product

Run the `product-onboard` skill, which also enables the product in the catalog, or copy [`.factory/` from the skeleton](../templates/workspace-skeleton/) into the workspace root and fill in `repos.yaml`. Build the tree with `bin/bootstrap.sh <workspace-url>`; it keeps the cloned `repos/` out of the workspace's git through `.git/info/exclude`. Then `bin/factory-catalog enable <product>`.

## Moving a workspace to `.factory/`

Workspaces set up before this layout have these files in the root and `docs/agents/`. Moving them changes product files, so first show the owner every move and edit below, as they apply to their workspace, and make them only on the owner's yes. From the workspace root, on a branch:

```bash
mkdir .factory && git mv repos.yaml factory-policy.yaml .factory/
git mv docs/agents/issue-tracker.md .factory/issue-tracker.md
git mv docs/agents/triage-labels.md .factory/labels.md
```

Then write `.factory/AGENTS.md` from the factory section of the product's `AGENTS.md`, take that section and the `/factory-policy.yaml` line in `CODEOWNERS` out, and drop `agents:` from `repos.yaml` if it named the old paths. Keep a doc under `docs/agents/` when the product's own skills use it, and point `agents.*` at it. Check it with `validate_workspace`.

## Guardrail files

During agent runs started by `bin/factory-run`, agents may not edit `.factory/**`, the files that steer agents or reviews (`AGENTS.md`, `CLAUDE.md`, `docs/agents/**`, `CODEOWNERS`, `.github/**`, `.gitignore`) in the workspace, anything in the factory, or the CI configuration of any product repo (`.github/workflows/**` and the other CI files listed in `guards/check-protected-path`). Humans change those through normal PRs.
