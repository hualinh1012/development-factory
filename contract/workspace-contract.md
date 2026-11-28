# Workspace contract (v1)

Every product workspace (L2) provides these files. The factory reads them instead of hard-coding anything about a product. `bin/bootstrap.sh` refuses to build a product tree whose workspace does not satisfy the contract.

| Path (from workspace root) | Purpose |
|---|---|
| `repos.yaml` | Machine-readable product facts (schema below) |
| `AGENTS.md` | Product context and conventions; may tighten factory rules |
| `CLAUDE.md` | One line: `@AGENTS.md` |
| `docs/agents/issue-tracker.md` | How to read, list, create, label and comment on tickets in this product's tracker |
| `docs/agents/triage-labels.md` | Which label string this product uses for each factory status (table below) |
| `.gitignore` | Must ignore `/repos/*` (the cloned code repos), keeping `repos/README.md`, `AGENTS.md` and `CLAUDE.md` |

The two `docs/agents/` paths can be moved with `agents.issue_tracker` and `agents.labels` in `repos.yaml`. Everything else (architecture, ADRs, specs, glossary) is found through the workspace `AGENTS.md`, not through fixed paths.

## `repos.yaml`

```yaml
contract_version: 1            # required; this document describes version 1
factory_version: v0.1.0        # required; the factory tag this product runs on
product: example               # required; short product name
agents:                        # optional path overrides
  issue_tracker: docs/agents/issue-tracker.md
  labels: docs/agents/triage-labels.md
protected:                     # optional; globs (workspace- or repo-relative) agents may not edit in any repo
  - "**/migrations/**"
repos:                         # required; at least one
  - name: example-api          # required; folder under repos/ (letters, digits, . _ - only)
    url: https://github.com/example/example-api.git   # required; HTTPS preferred
    branch: main               # required; default branch
    owns: [billing, public-api]  # optional; areas this repo owns, used by triage to route tickets
    protected: ["internal/auth/**"]  # optional; repo-relative globs agents may not edit
    commands:                  # optional; commands stage runs may execute in this repo
      test: "go test ./..."
      lint: "golangci-lint run"
```

Globs: `**` matches any number of path segments (including none), `*` matches within one segment.

## Status labels

The labels doc maps every factory status (see the [state machine](../workflows/state-machine.md)) to a label string in the product's tracker. All of these must be mapped:

| Factory status | Default label |
|---|---|
| `triage` | `needs-triage` |
| `needs-info` | `needs-info` |
| `ready-for-agent` | `ready-for-agent` |
| `ready-for-human` | `ready-for-human` |
| `in-progress` | `in-progress` |
| `in-review` | `in-review` |
| `changes-requested` | `changes-requested` |
| `approved` | `approved` |
| `needs-human` | `needs-human` |
| `wontfix` | `wontfix` |
| sizes `XS` `S` `M` `L` | `size:XS` `size:S` `size:M` `size:L` |

Status labels are exclusive: a ticket carries at most one at a time.

## Setting up a new product

Copy [`templates/workspace-skeleton/`](../templates/workspace-skeleton/) into a new repo, or run the `setup-matt-pocock-skills` skill in it, then fill in `repos.yaml`. Build the tree with `bin/bootstrap.sh <workspace-url>`.

## Guardrail files

During agent runs started by `bin/factory-run`, agents may not edit the files that configure their own guardrails: the workspace's `repos.yaml`, `AGENTS.md`, `CLAUDE.md`, `.gitignore` and `docs/agents/**`, or anything in the factory. Humans change those through normal PRs.
