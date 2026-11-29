# Workspace contract (v2)

Every product workspace provides these files. The factory reads them instead of hard-coding anything about a product. `bin/bootstrap.sh` refuses to build a product tree whose workspace does not satisfy the contract.

| Path (from workspace root) | Purpose |
|---|---|
| `repos.yaml` | Machine-readable product facts (schema below) |
| `factory-policy.yaml` | v2: the factory's autonomy for this product. Owned by the factory maintainer only |
| `CODEOWNERS` (root, `.github/` or `docs/`) | v2: names the factory maintainer for `/factory-policy.yaml` |
| `AGENTS.md` | Product context and conventions; may tighten factory rules |
| `CLAUDE.md` | One line: `@AGENTS.md` |
| `docs/agents/issue-tracker.md` | How to read, list, create, label and comment on tickets in this product's tracker |
| `docs/agents/triage-labels.md` | Which label string this product uses for each factory status (table below) |
| `.gitignore` | Must ignore `/repos/*` (the cloned code repos), keeping `repos/README.md`, `AGENTS.md` and `CLAUDE.md` |

Contract v1 (no `tracker`, no policy) is still accepted by `bin/bootstrap.sh` and `bin/factory-run`; the pull pipeline (step worker, supervisor, dashboard) needs v2. The two `docs/agents/` paths can be moved with `agents.issue_tracker` and `agents.labels` in `repos.yaml`. Everything else (architecture, ADRs, specs, glossary) is found through the workspace `AGENTS.md`, not through fixed paths.

## `repos.yaml`

```yaml
contract_version: 2            # required; 1 or 2 (this document describes 2)
factory_version: v0.2.0        # required; the factory tag this product runs on
product: example               # required; short product name
tracker:                       # v2, required: how the tracker adapter reaches the tracker
  type: github                 # github | local
  repo: example/example-workspace   # github: owner/name; local: `path:` (folder of JSON tickets)
deploy:                        # v2, optional: product-level deploy, verification and rollback (L10)
  command: "make deploy ENV=prod"
  verify: "make smoke ENV=prod"
  rollback: "make rollback ENV=prod"
agents:                        # optional path overrides
  issue_tracker: docs/agents/issue-tracker.md
  labels: docs/agents/triage-labels.md
protected:                     # optional; globs agents may not edit in any repo (added to the factory's CI defaults)
  - "**/migrations/**"
repos:                         # required; at least one
  - name: example-api          # required; folder under repos/ (letters, digits, . _ - only)
    url: https://github.com/example/example-api.git   # required; HTTPS preferred
    path: .                    # optional; only "." : this repo is the workspace itself (single-repo product)
    branch: main               # required; the branch factory PRs target and L8 merges into
    release_branch: main       # optional; the branch the product deploys from, reached only by PRs from `branch` (see below)
    owns: [billing, public-api]  # optional; areas this repo owns, used by triage to route tickets
    protected: ["internal/auth/**"]  # optional; repo-relative globs agents may not edit
    commands:                  # optional; commands step runs may execute in this repo
      test: "go test ./..."
      lint: "golangci-lint run"
      e2e: "make test-integration"   # v2: run by L9 after merge (else `test`)
```

Globs: `**` matches any number of path segments (including none), `*` matches within one segment.

## Branches

`branch` is where the factory works: L4 branches from it and opens its PRs against it, L8 merges into it, and L9 tests it. Keep the factory's checkout of each repo on `branch`.

A product that deploys in batches sets `release_branch` too (for example `branch: develop`, `release_branch: main`). A person merges `branch` into `release_branch` with a merge commit and deploys from there; `deploy.verify` checks the release branch. Nothing else lands on `release_branch`, so there are no release or hotfix branches and no merge back. The guards refuse a direct push to `branch`, `release_branch` and the remote's default branch.

## Single-repo products

A small product can skip the separate workspace: the code repo carries the workspace files itself (`repos.yaml`, `factory-policy.yaml`, `CODEOWNERS`, `docs/agents/`, `AGENTS.md`, `CLAUDE.md`) and its one `repos` entry has `path: .`. It must be the only repo, and it needs no `repos/` folder. Bootstrap installs the factory git hooks in it, and runs work in its root. The workspace guardrail files are then off-limits to agents inside the code repo too, as are `.github/**` and `.gitignore`.

## Status labels

The labels doc maps every factory status to a label string in the product's tracker, as table rows of the form `` | `status` | `label` | ``. In v2 all 31 statuses in the [state machine](../workflows/state-machine.md) must be mapped, plus the sizes; the [skeleton's labels doc](../templates/workspace-skeleton/docs/agents/triage-labels.md) is a complete example with the factory defaults (each status's own name, except `triage` → `needs-triage`; sizes `size:XS` … `size:L`). Create the labels with `trackers/<type>/adapter --workspace <dir> ensure-labels`.

Status labels are exclusive, and only the factory's step worker sets them.

## `factory-policy.yaml`

How much autonomy the factory has for this product ([business architecture §6](../docs/architecture/B-business-architecture.md#6-product-policy)). Only the factory maintainer changes it (BR-17): `CODEOWNERS` names them, branch protection requires their review, and agents can never edit it.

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

## Setting up a new product

Copy [`templates/workspace-skeleton/`](../templates/workspace-skeleton/) into a new repo, or run the `setup-matt-pocock-skills` skill in it, then fill in `repos.yaml`. Build the tree with `bin/bootstrap.sh <workspace-url>`.

## Guardrail files

During agent runs started by `bin/factory-run`, agents may not edit the files that configure their own guardrails: the workspace's `repos.yaml`, `factory-policy.yaml`, `CODEOWNERS`, `.github/**`, `AGENTS.md`, `CLAUDE.md`, `.gitignore` and `docs/agents/**`, anything in the factory, or the CI configuration of any product repo (`.github/workflows/**` and the other CI files listed in `guards/check-protected-path`). Humans change those through normal PRs.
