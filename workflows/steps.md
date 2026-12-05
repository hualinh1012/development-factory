# Steps

The factory's pipeline is ten **steps** (L1–L10) plus a supervisor. Each step is an independent worker that picks tickets in its input status, claims them, does its work and hands them on. What each step may do (statuses, runner, skill, repo, edits, commands, timeout, attempts, parallelism, model tier, token) is defined once in [steps.yaml](steps.yaml). Why it works this way is in the [architecture](../docs/architecture/README.md); statuses are in the [state machine](state-machine.md).

| Step | Input → working | Outputs | Runner | Skill |
|---|---|---|---|---|
| L1 Intake | *(none)* → `intake` | `triage`, `wontfix` | script | `intake` (fuzzy duplicates) |
| L2 Triage / grill | `triage` → `triaging` | `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix` | agent | `triage` |
| L3 Pickup + design | `ready-for-agent` → `designing` | `planned`, `blocked` | agent | `design` |
| L4 Implement | `planned` → `implementing` | `in-review` | agent | `implement` (+ `tdd`, `pr`) |
| L5 PR + review | `in-review` → `reviewing` | `approved`, `changes-requested` | agent | `code-review` |
| L6 Fix comments | `changes-requested` → `fixing` | `in-review` | agent | `feedback` |
| L8 Merge | `approved` → `merging` | `merged`, `awaiting-merge`; `changes-requested` (conflicts, failed checks), `in-review` (new commits since the verdict) | script | `merge` (rules) |
| L7 Feedback + tech debt | `merged` → `harvesting` | `ready-to-test` | agent | `harvest` |
| L9 Automated tests | `ready-to-test` → `testing` | `ready-to-deploy`, `test-failed` | script (+ agent on failure) | `verify-tests` |
| L10 Deploy + verify | `ready-to-deploy` → `deploying`, `deployed` → `verifying` | `deployed`, `done`, `deploy-failed` | script, batch (+ agent on failure) | `deploy` |

Every step may also hand on to `needs-human`. L7 runs after L8, on what shipped.

## Running steps

| Command | Does |
|---|---|
| `bin/factory-step <step> <product> [--agent claude]` | One pass: claim one ticket (L10: the whole batch), run it, hand on, report |
| `bin/factory-step claim\|complete\|release …` | The same pass split in three, for a run a person does by hand |
| `bin/factory-supervise <product>` | Stale claims, labels left in transition, blocked tickets, answered questions, person-merged PRs, review cap |
| `bin/factory-up [--steps L1-L6]` | Local mode from a terminal: supervisor plus steps in a loop; `--ticket <id>` takes one ticket end to end |
| `bin/factory-doctor` | Is this machine ready: tools, agent CLIs, signing key, and each product's repos, hooks, git host login and tracker credentials |
| `factory-run` skill | Local mode from a chat: the conductor |
| `factory-get-ready` skill | Gets a machine ready to run the factory, as an interview with its owner |
| `bin/factory-ops-render <ops-repo>` | Automation mode: one GitHub Actions workflow per step |
| `bin/factory-dashboard` | The dashboard over every product |
| `trackers/<type>/adapter` | The tracker adapter (`list`, `get`, `claim`, `release`, `set-status`, `comment`, `create`, `find`, `close`, `ensure-labels`) |

A product's `factory-policy.yaml` sets each step's mode: `factory` (the default for L1–L7 and L9), `human` (the default for L8 and L10: the worker claims, then hands the ticket to a person as `awaiting-merge` or `awaiting-deploy`), or `off` (the step picks nothing).

## Before the pipeline: product skills

A product enters the factory through five skills run with a person in a chat, in order: `product-onboard` (code repos → contract-v2 workspace), `product-grill` (the product brief), `product-baseline` (the product as it is, with evidence), `product-target` (target architecture and gap table) and `product-next` (a ranked roadmap, and the first tickets filed into L1). They live in `skills/factory/` and write to the workspace on branches the person merges. The brief, baseline, target and roadmap are [versioned documents](../skills/_shared/versioned-documents.md): a run writes the next semantic version and never rewrites an accepted one.

## Result JSON

An agent run ends by writing `result.json` in its result folder (the run context names it). The worker validates it, then creates the tickets, posts the run's one report comment (with the result's `comment` in it), deletes the run's claim comment and sets the label. Agents never set labels themselves, and L2 and L3 never post on the ticket: what they write for people goes in `comment`.

```json
{"label": "in-review",
 "summary": "Implemented the CSV export with 6 tests; opened PR #57.",
 "outcome": "handed-on",
 "links": {"pr": "https://github.com/example/example-api/pull/57"},
 "create_tickets": [{"title": "Flaky date parsing in export", "body_file": "followup-1.md",
                     "fingerprint": "repo:example-api|kind:techdebt|file:export/dates.py"}]}
```

| Field | Required | Notes |
|---|---|---|
| `label` | always | One of the step's outputs, or `needs-human` |
| `summary` | always | For people: one to three sentences, under 600 characters; or a `summary.md` beside it. Never quote secrets |
| `outcome` | no | `handed-on` (default) or `to-human` |
| `comment`, `comment_file` | L2 `needs-info` | Markdown the worker puts in the run's report comment, under a `Details` heading and its own AI disclaimer: L2's brief or triage notes, L3's design. Required for L2 `needs-info`: the reporter's questions |
| `links` | L4 | `pr` is required to leave L4. L5 reviews the PR its run context names, and the worker records it |
| `repo`, `size` | L2 `ready-for-agent` | Target repo from `repos.yaml`; `XS`, `S`, `M` or `L`. The worker sets the size label and downgrades to `ready-for-human` when the size isn't eligible or the ticket is above the generation limit |
| `design` | L3 `planned` | `{"complexity": "low\|medium\|high", "open_points": n}`; picks L4's model tier |
| `blocked_by` | L3 `blocked` | Ticket ids; the supervisor unblocks when all are closed |
| `verdict` | L5 | `{"value": "approve\|request-changes", "sha": "<PR head>", "merge_risk": "two-way\|one-way"}`; the worker checks the SHA and posts the signed verdict on the PR |
| `create_tickets` | no | `title`, `body` or `body_file`, `fingerprint` (required in L7, L9, L10). L2 may add `"status": "triage"` for split children; others enter at L1 |

Files named in a result (`comment_file`, `body_file`) are paths inside the result folder, usually a bare name. Scratch files go there too.

## Markers

The worker records its bookkeeping as hidden markers: `claim` (deleted when the run ends), `release`, `report` (the record of every run, and the run's only comment), `verdict` (on the PR), `batch`, and `origin` and `fingerprint` in the body of tickets it creates. With `FACTORY_SIGNING_KEY` set, the markers that steer the pipeline carry an HMAC signature; the worker and supervisor ignore unsigned ones, and L8 never merges without the key. Formats are in [data architecture §4](../docs/architecture/C-data-architecture.md#4-markers-in-tickets-and-prs).

## Model tiers

Each agent run uses a tier (`small`, `medium`, `large`) from `steps.yaml`, which the product policy may override (`models:`). L4 picks it from the L3 design's complexity, L6 uses at least L4's tier, and every retry moves one tier up. Each agent adapter maps tiers to its models in `adapters/<agent>/models.yaml`.
