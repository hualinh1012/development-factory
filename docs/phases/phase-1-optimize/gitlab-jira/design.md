# Design: GitLab git host and Jira tracker

Status: draft for the maintainer's approval, 2026-12-01.

## Intent

Let the factory work on products whose tickets live in **Jira** and whose code lives on **GitLab**, starting with `hub-ai-skills`. Today that product is onboarded at contract v1 and disabled, because the factory reaches trackers only through `github` and `local` adapters and reaches PRs only through `gh`.

The factory serves many products, so tracker and git host become **two independent per-product choices**. Any pairing works: GitHub Issues + GitHub, Jira + GitHub, Jira + GitLab, GitHub Issues + GitLab, local + either.

## Goals

- A `jira` tracker type behind the existing `Tracker` interface (`bin/lib/factory/trackers/base.py`): claim protocol, labels as status, comments, create, close, fingerprints.
- A `gitlab` git host behind a new git-host interface, with today's GitHub code as the `github` backend.
- Steps L1–L6 run end to end on Jira + GitLab, the L8 human hand-over (`human_L8`) routes an approved MR to a person, and L7 harvests after a person merges. This is "up to an approved MR".
- Guards, step command allowlists and step skills work the same way on either host.
- Each product describes its own ticket flow in its `.factory/` (intake filter, tracker-status mirror, who closes, who un-drafts), and every tracker honours it: GitHub as well as Jira. Unset, each setting is today's behaviour.
- `hub-ai-skills` can be re-mapped to contract v2 with `tracker: {type: jira}` and enabled.

## Non-goals

- Factory-mode merge (L8 `mode: factory`) and L9/L10 on GitLab are built for parity (the interface has `merge`) but are not exercised on a live product here; `hub-ai-skills` keeps L8 and L10 human.
- Automation mode (the factory ops repo, `bin/factory-ops-render`, GitHub Actions): local mode only (`bin/factory-step`, `bin/factory-supervise`, `bin/factory-up`). A GitLab CI ops template is a later project.
- Self-hosted GitLab or Jira Data Center: gitlab.com and Jira Cloud only, though URLs are configurable so nothing hard-codes them.
- Bitbucket, Linear, Azure DevOps.

## Anti-goals (a failure even if it works)

- **Any change in how GitHub products behave.** `personal-storage` must run exactly as before. The GitHub backend is moved, not rewritten; `tests/pipeline.test.sh`, `tests/guards.test.sh` and the other suites pass with no edits to their GitHub expectations.
- Reading any tracker's own status field, workflow, boards or custom fields as factory state ([BR-15](../../../architecture/B-business-architecture.md#5-business-rules)). Labels stay the state machine. A tracker status is only *written*, as a one-way mirror the product opts into (see "Product workflow settings"), and never read back to decide anything.
- Agents holding Jira or GitLab write credentials beyond what GitHub runs hold today, or any route around the guards (merge, label, close).

## Constraints

- Hard rules in [AGENTS.md](../../../../AGENTS.md) hold on every host: no agent merges, no push to `branch`/`release_branch`/default, no force-push, no `--no-verify`, only the step worker changes labels and closes tickets.
- Factory markers are `<!-- factory:… -->` strings, HMAC-signed by the worker (`bin/lib/factory/markers.py`). They must round-trip byte for byte through comments on both new systems.
- Python stdlib only in `bin/lib/factory` (no new pip dependencies). CLIs: `gh` (exists), `glab` (new); Jira through REST from Python, no CLI.
- Credentials come from the environment, never from files in a workspace: `GITLAB_TOKEN` (read by `glab`), `JIRA_EMAIL` + `JIRA_API_TOKEN`.

## Approaches

Three ways to add GitLab were considered; the maintainer chose **1**.

1. **A git-host interface with a GitHub and a GitLab backend (chosen).** `githost.py` becomes a package; the GitHub code moves in unchanged; the worker asks for a repo's host instead of calling module functions. Mirrors the tracker design, isolates GitHub, and a third host is one more backend.
2. **A shim that makes `glab` look like `gh`.** Worker untouched, but the JSON shapes differ in many places (pipelines vs check runs, discussions vs review threads, draft semantics). Fragile; rejected.
3. **One REST client for both hosts.** One code path, but rewrites working GitHub code, which works against the first anti-goal. Rejected.

Jira had one sensible way: a new `Tracker` backend over the Jira Cloud REST API, like `github.py` over `gh`.

## Design

### Configuration (`repos.yaml`, contract v2)

Every product-specific value lives in the product's `.factory/`, never in the factory: the factory ships the mechanism, the contract fields, and skeleton examples. The values below are illustrative.

```yaml
# <product>/.factory/repos.yaml
tracker:
  type: jira                       # github | local | jira
  site: https://example.atlassian.net
  project: EX                      # every query is scoped to it
  intake: >-                       # optional JQL ANDed onto L1's queue only (tickets with no factory label)
    sprint in openSprints() AND status in ("Ready")
  close: {}                        # optional: transition names for done / wontfix; empty = a person closes
repos:
  - name: example-api
    url: https://gitlab.com/example/example-api.git
    host: gitlab                   # optional: github | gitlab; inferred from the URL's host (github.com, gitlab.com)
    pr: {ready: person}            # optional: who un-drafts factory PRs; default factory
```

The **status workflow mapping** is a third, optional column in the product's labels doc (`.factory/labels.md`), which already says what each factory status is called in the product's tracker:

```markdown
| Factory status | Label in our tracker | Tracker status |
|---|---|---|
| `designing` | `designing` | In Progress |
| `in-review` | `in-review` | Validation |
| `triage` | `needs-triage` | |
```

An empty or missing third column means "leave the tracker status alone". Two-column rows stay valid, so existing labels docs need no change. The parser in `config.py` and `validate_workspace` accept both forms; the contract and the skeleton's `labels.md` document the column.

### Product workflow settings (every tracker)

A product's ticket flow is its own, so the three workflow settings are part of the `Tracker` interface, not of the Jira backend. Each backend implements them in its tracker's terms. Left unset, each one reproduces today's GitHub behaviour exactly. That is why `personal-storage`, whose flow matches the factory's defaults today, needs no change to its `.factory/`, and could later describe a different flow there without any factory change.

| Setting | Where | Unset (today's behaviour) | `github` | `jira` | `local` |
|---|---|---|---|---|---|
| Intake filter | `tracker.intake` in `repos.yaml` | every open ticket without a factory label enters L1 | GitHub search qualifiers added to `gh issue list --search`, e.g. `assignee:alice milestone:"Sprint 12" -label:epic` | JQL ANDed onto the query | not supported; a config error if set |
| Status mirror | third column of `labels.md` | the tracker's own status is never touched | the issue's item in a GitHub Projects board: `tracker.board: {project: <owner>/<number>, field: Status}`, set with `gh project item-edit`; the column holds the option name | the workflow transition that leads to the named status | not supported |
| Close | `tracker.close` in `repos.yaml` | `done` and `wontfix` close the ticket (GitHub: completed / not planned) | `close: {}` means a person closes; the worker only labels | transition names; `{}` means a person closes | always closes |

Shared rules for all three:

- **Intake** applies only to L1's queue (open tickets with no factory label). Once a ticket carries a factory label, it is found by label alone, so a ticket whose tracker status the mirror changed is still found. A filter that names a person uses their id, never "current user", which would mean the factory's own account. Tickets outside the filter keep any label they carry and are never listed for L1.
- **The status mirror** is one-way and best effort. The worker sets the tracker status after the label swap, so labels stay the truth if it fails. A missing transition or board option is logged in the run report and changes nothing else. The factory never reads the tracker status back to decide anything. A GitHub mirror needs the `project` scope on the worker's token (`FACTORY_GH_TOKEN`) and an issue already added to the board; the worker adds it if it isn't there.
- **Close.** With close turned off, `close` sets the `done`/`wontfix` label and leaves the ticket open. The tracker reports `closes = False`, and the supervisor's "reopened" rule in `closed_by_people` (an open ticket labelled `done`/`wontfix` goes back to `triage`) then runs only when `closes` is True. A Jira ticket counts as closed when its status category is Done.

[BR-15](../../../architecture/B-business-architecture.md#5-business-rules) changes to: labels are the factory's state; a product may opt in to the factory *writing* its tracker's own status (a Jira workflow status, a GitHub Projects field) as a mirror, which the factory never reads. The `github.py` docstring ("never Projects") changes to match.

`host` is per repo, because a product could in principle mix hosts; inference from the URL means existing `repos.yaml` files need no change. A URL on any other domain without `host:` is a config error. `config.py` validation and [the contract](../../../../contract/workspace-contract.md) are updated; `bin/lib/contract.sh` `validate_workspace` checks the new fields.

### Git host interface

`bin/lib/factory/githost/` with `__init__.py` (`for_url(url)`, `for_repo(repo_cfg)`, `GitHostError`), `github.py` (today's functions, moved verbatim into a `GitHubHost` class), `gitlab.py`.

| Method | Today's GitHub function | GitLab (through `glab`) |
|---|---|---|
| `pr_info(url)` | `pr_info` | `glab mr view <n> -R <path> --output json` plus `glab api` for the head pipeline's jobs and approvals. Same normalized dict: `state` OPEN/MERGED/CLOSED, `draft`, `head`, `base`, `branch`, `mergeable` (CONFLICTING when `detailed_merge_status` is `conflict` / `has_conflicts`), `merge_commit`, `files`, `checks`, `reviews`, `comments` (non-system notes) |
| `review_threads(url)` | `review_threads` | `glab api projects/:id/merge_requests/:iid/discussions` (paged); a thread is a discussion with `resolvable: true`; `resolved` from the discussion; `path`/`line` from the first note's `position` |
| `unresolved_threads`, `checks_red`, `checks_green` | same | shared base-class code over the normalized dicts |
| `comment(url, body)` | `comment` | `glab api -X POST …/notes` with the body on stdin (GitLab Markdown hides `<!-- -->`, as GitHub does) |
| `mark_ready(url)` | `mark_ready` | `glab mr update <n> --ready` |
| `merge(url, head)` | `merge` | `glab mr merge <n> --squash --sha <head>` (parity only) |
| `pr_ref(number)` | hard-coded in `workdir.resolve` | `refs/merge-requests/<n>/head` (GitHub: `refs/pull/<n>/head`) |
| `parse_pr_url(url)` | regexes in `worker.find_prs` and `review_threads` | `https://gitlab.com/<group/…/project>/-/merge_requests/<n>`; nested groups allowed |
| `linked_prs(ticket)` | `linked_prs` (GitHub issue timeline) | see "Finding a ticket's PRs" |

Check states map into the existing GOOD/BAD sets: GitLab job `success`/`skipped`/`manual` (allowed to fail) → GOOD, `failed` (not `allow_failure`) / `canceled` → BAD, anything running or pending → PENDING. An MR with no pipeline has no checks, as a GitHub PR without workflows does today. Reviews: an approval → `APPROVED`; GitLab's "request changes" reviewer state → `CHANGES_REQUESTED`.

Worker changes are mechanical: every `githost.x(url)` becomes `githost.for_url(url).x(url)`; `workdir.resolve` takes the ref from the host; `find_prs` matches PR URLs of any configured host against the product's own repos.

### Finding a ticket's PRs

`linked_prs` depends on the pairing:

- GitHub Issues + GitHub: today's timeline query, unchanged.
- Any other pairing: the host searches open and merged PRs in the product's own repos whose source branch or title contains the ticket's reference (`EX-123`, or `#123` for GitHub Issues), e.g. `glab mr list -R <path> --search EX-123 --all`. Results are re-checked with a word-boundary match so `EX-12` does not match `EX-123`. The L4 skill already names branches after the ticket; products whose rules require a pattern keep it.

### Jira tracker

`bin/lib/factory/trackers/jira.py`, a `Tracker` subclass over Jira Cloud REST **v2** with `urllib` and basic auth (`JIRA_EMAIL:JIRA_API_TOKEN`). v2 is chosen over v3 because v2 comment and description bodies are plain strings, so markers round-trip unchanged; v3 uses Atlassian Document Format.

| Primitive | Jira REST v2 |
|---|---|
| `_list_open(label)` | `POST /rest/api/2/search` JQL `project = <project> AND statusCategory != Done [AND labels = "<label>"] ORDER BY created ASC`, fields `summary,labels,status,created,updated`, paged |
| `_list_closed(limit)` | JQL `project = <project> AND statusCategory = Done ORDER BY updated DESC`; `close_reason` from the resolution (`Won't Do`/`Duplicate` → not_planned, else completed) |
| `_get(key)` | `GET /issue/<key>?fields=summary,description,labels,status,created,updated,comment`; comments paged through `/issue/<key>/comment` |
| `_add_label` / `_remove_label` | `PUT /issue/<key>` `{"update": {"labels": [{"add": l}]}}` / `remove` |
| `_comment` / `_delete_comment` | `POST /issue/<key>/comment` (returns its id) / `DELETE /issue/<key>/comment/<id>` |
| `_create(title, body, labels)` | `POST /issue` with `project`, `summary`, `description`, `labels`, `issuetype` (default `Task`; `tracker.issue_type` overrides) |
| `_close(key, status)` | find the transition named in `tracker.close.<status>` among `GET /issue/<key>/transitions` and `POST` it. With no `close` config, or no such transition, the ticket keeps its labels (`done`/`wontfix`) and stays in its Jira state; the run log says so |
| `_search_body(text)` | JQL `text ~ "\"<fp>\""` within the project (callers re-check, as today) |
| `_ensure_label` | no-op: Jira creates a label the first time it is set. `ensure-labels` validates instead that no mapped label contains a space, which Jira refuses |

Ticket ids are Jira keys (`EX-123`). `base._num` changes to sort by the numeric suffix after the last `-` (today it is `int(tid)`, which gives 0 for a key); plain numbers sort as before. Summaries that print `#<id>` go through a new `tracker.ref(id)`: `#123` on GitHub and local, `EX-123` on Jira.

Intake, the status mirror and close follow "Product workflow settings" above. In Jira terms: the intake JQL is ANDed onto the L1 query; the mirror finds the transition to the named status through `GET /issue/<key>/transitions`; close uses the transition names in `tracker.close`.

**Markers.** Markers in Jira comments are visible as text, because Jira has no hidden comment syntax. Report markers carry JSON, and Jira's wiki renderer may alter `{ } [ ] * _`. So the first plan task is a spike: post a signed report to a test ticket (with the owner's OK), read it back through REST v2, and check that the HMAC verifies. If it doesn't, the Jira backend alone wraps each marker in `{noformat}` on write and unwraps it on read. `markers.py` and the GitHub path stay untouched either way. Report prose stays Markdown; Jira shows it as plain text, which is readable.

### What agents use

Agents today read tickets with `gh issue view|list` and handle PRs with `gh pr …`, from per-step `commands` in `workflows/steps.yaml`, shown in the run context by `bin/factory-run`.

- `commands` keeps only tool-neutral commands (git). Two new per-step maps hold the rest: `tracker_commands: {github: […], local: […], jira: […]}` and `host_commands: {github: […], gitlab: […]}`. `bin/factory-run` adds the ones for the product's tracker and the run's repo host. The GitHub lists are today's, so GitHub runs see the same allowlist.
- **Agents never hold a Jira token.** A Jira API token can't be made read-only. So the worker writes `ticket.json` (the ticket with its comments) into the run's result folder before the agent starts. For L2 and L7, which look for duplicates, it also writes `open-tickets.json` (key, title, labels of open tickets in the project). The Jira entry in `tracker_commands` is empty. This snapshot is written for every tracker, but GitHub runs keep `gh issue view` too, so nothing changes for them.
- **Credentials.** The worker's credentials are `FACTORY_JIRA_EMAIL`, `FACTORY_JIRA_API_TOKEN` and `FACTORY_GITLAB_TOKEN`. They are added to `SCRUB` in `worker.py` and handled in `identity.py` the way `FACTORY_GH_TOKEN` is. Agents get `GITLAB_TOKEN` for an agent account that may push branches and create and comment on MRs, which is the same exposure GitHub runs have with `gh` today. A product that wants a dedicated Jira account restricted to its project points `FACTORY_JIRA_*` at it.
- **Drafts.** A new per-repo `pr: {ready: factory | person}` setting controls who un-drafts. The default `factory` keeps today's behaviour: L4's `complete()` and `human_L8` mark the PR ready. With `person`, neither does, and `human_L8` hands over a draft. MR labels and disclaimers a product requires come from the product's own rules, which L4 follows (for example `glab mr create --draft --label <label>`). The guards allow `--label` on `mr create`, as they do for `gh pr create`.
- GitLab equivalents in `host_commands.gitlab`: `glab mr create --draft`, `glab mr view`, `glab mr diff`, `glab ci status`/`glab ci view`, `glab mr note`, `glab api` (GET only).
- Step skills (`skills/factory/{implement,code-review,feedback,harvest,merge}`) stop naming `gh` commands directly and say "PR (MR on GitLab)", pointing at the run context's allowed commands. The run context gains `host: github|gitlab` and `tracker: github|local|jira`.

### Guards

`guards/check-git-command` gains a `glab` branch beside `gh`, with the same rules and the same fail-closed stance:

- always: deny `glab mr merge`, `glab mr approve`, and `glab api` calls to `…/merge_requests/<n>/merge` or `/approve`
- in factory runs: deny `glab label …`, `glab issue close|reopen|delete`, `glab mr close|reopen|delete`, `glab mr update` with `--label`/`--unlabel`/`--remove-source-branch`, and any `glab api` call with `-X`/`--method` other than GET except `POST …/notes` and `POST …/merge_requests` (MR creation)
- agents hold no Jira credentials, so there is no Jira rule to enforce; `trackers/*/adapter` is denied in runs, as it should already be

`tests/guards.test.sh` gets the `glab` cases; its existing `gh` cases stay as they are.

### Onboarding

`skills/factory/product-onboard` recon names the GitLab and Jira equivalents (`glab repo view`, `glab label list` is not needed for Jira, the Jira project's labels via JQL) and `trackers/jira/adapter --workspace … ensure-labels` validates labels. The workspace skeleton and `templates/repos.yaml` show the new fields as comments.

### Tests

- A fake `glab` on `PATH` (as the suites fake `gh` today) answering from fixture JSON, and a fake Jira: a small stdlib `http.server` fixture started by the test, with `tracker.site` pointing at it.
- `tests/pipeline.test.sh` runs its existing GitHub scenarios unchanged, plus the same L1→L6→human-L8→L7 walk on Jira + GitLab and on one mixed pairing (Jira + GitHub).
- Unit-level checks for the GitLab normalizer (pipeline states, conflicts, discussions) and the Jira claim protocol (two racing claims, one wins; marker round-trip with a signing key).
- The workflow settings on GitHub through the fake `gh`: an intake filter narrows L1's queue, a mapped status sets the Projects field, `close: {}` leaves the issue open and the supervisor doesn't bounce it. Plus a test that a GitHub workspace with none of these settings makes exactly today's `gh` calls.

### Rollout for `hub-ai-skills`

1. Land this in the factory and tag a release (the workspace pins `factory_version`; `v0.2.0` does not exist yet).
2. Re-map `hub-ai-skills` with `product-onboard` to contract v2. Its owner's choices (intake filter, status mapping, who closes, who un-drafts, label names) are written in `products/hub-ai-skills/.factory/` (`repos.yaml` and `labels.md`), not here. `glab` and the `FACTORY_*` and `GITLAB_TOKEN` variables are set on the machine.
3. Labels that clash with labels the product already uses are settled in that re-map: renamed in `labels.md`, or cleared from the tickets first.
4. Run a dry pass of L1 and L2 on one intake ticket, then enable the product in the catalog.

## Left to the builder

- Exact `glab` flags and JSON field names, checked against the installed `glab` version; pin the minimum version in the docs.
- Paging sizes, retry and rate-limit handling for Jira (429 with `Retry-After`).
- Whether `GitHubHost` keeps module-level aliases for one release so outside callers don't break (none were found in this repo).

## Calls made in writing this (correct any)

- Product-specific values (intake filter, status mapping, close transitions, who un-drafts) live only in the product's `.factory/`. The status mapping is a third column in `labels.md`, beside the label it goes with, rather than a new file.
- On GitHub, the "tracker status" is a field on a GitHub Projects board, because a GitHub issue has no status of its own beyond open and closed. The local tracker supports only close.
- Agents hold no Jira token: they read ticket snapshots the worker writes.
- Markers are spiked first, and the Jira-only `{noformat}` wrapper is the fallback.
