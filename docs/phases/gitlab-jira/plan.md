# GitLab git host, Jira tracker and per-product workflow settings: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The factory runs L1–L6, the human L8 hand-over and L7 on products whose tickets are in Jira and code is on GitLab, and every product (GitHub ones included) describes its own ticket flow in its `.factory/`.

**Architecture:** Two independent seams chosen per product. Git host: `bin/lib/factory/githost/` becomes a package with `GitHubHost` (today's code, moved) and `GitLabHost` (`glab`), picked per repo from its URL or `host:`. Tracker: a `JiraTracker` beside `GitHubTracker` under the existing `Tracker` base, plus three workflow settings (intake, status mirror, close) that the base class defines and every backend implements.

**Tech Stack:** Python 3 stdlib only (`urllib` for Jira REST v2), bash tests (`tests/run.sh`), `gh`, `glab`, `yq`, `jq`.

**Spec:** [`docs/phases/gitlab-jira/design.md`](design.md)

## Global Constraints

- No change in how GitHub products behave. Existing suites pass with **no edits to their GitHub expectations**: `tests/pipeline.test.sh`, `tests/guards.test.sh`, `tests/people.test.sh` (it calls `githost.linked_prs('o/api','7')` as a module function, so that name stays importable).
- Labels are the factory's only state. A tracker status is only written (mirror), never read to decide anything.
- Python stdlib only in `bin/lib/factory`; no pip dependencies.
- Product values live only in a product's `.factory/`. The factory ships mechanism, contract fields and skeleton examples (`EX`, `example.atlassian.net`).
- Credentials only from the environment: `FACTORY_JIRA_EMAIL`, `FACTORY_JIRA_API_TOKEN` (worker only, scrubbed from agents), `FACTORY_GITLAB_TOKEN` (mapped to `GITLAB_TOKEN`, as `FACTORY_GH_TOKEN` maps to `GH_TOKEN`).
- Jira Cloud REST **v2**; gitlab.com; local mode only (no automation-mode templates).
- Hard rules from `AGENTS.md` hold on both hosts: no agent merge or approve, no label or ticket-state change by agents, no push to protected branches.

## Review Focus

1. **A ticket key in a branch that contains it as a prefix** (`EX-12` vs `EX-123`): `linked_prs` must not attach the wrong MR. Test in Task 7.
2. **A Jira transition or a Projects option that doesn't exist**: the mirror logs and carries on, and the label swap still happened. Tests in Tasks 5 and 6.
3. **GitLab MR with no pipeline, or a pipeline still running**: `checks_green` is False with no checks only where GitHub's is (empty list → False), and running → PENDING, never GOOD. Test in Task 4.
4. **Nested GitLab groups in URLs** (`gitlab.com/a/b/c/proj/-/merge_requests/5`): parse to path `a/b/c/proj`, iid 5. Test in Task 4.
5. **A product with `close: {}` whose ticket a person later reopens in Jira**: the ticket stays `done` (no bounce to triage) and nothing crashes. Test in Task 5.

---

## File map

| File | Responsibility |
|---|---|
| `bin/lib/factory/githost/__init__.py` | `GitHostError`, `for_url`, `for_repo`, `host_of_url`, module aliases to the GitHub functions |
| `bin/lib/factory/githost/base.py` | `GitHost` base: shared `checks_red`, `checks_green`, `unresolved_threads` |
| `bin/lib/factory/githost/github.py` | `GitHubHost`: today's `githost.py` moved |
| `bin/lib/factory/githost/gitlab.py` | `GitLabHost` over `glab` |
| `bin/lib/factory/trackers/base.py` | workflow settings: `intake`, `mirror`, `closes`, `ref`, `_num` |
| `bin/lib/factory/trackers/github.py` | intake search, Projects mirror, optional close |
| `bin/lib/factory/trackers/jira.py` | `JiraTracker` over REST v2 |
| `bin/lib/factory/trackers/__init__.py` | load `jira` |
| `trackers/jira/adapter` | CLI entry, like `trackers/github/adapter` |
| `bin/lib/factory/config.py` | labels third column, `host` inference, workflow-setting validation |
| `bin/lib/factory/worker.py`, `supervisor.py`, `workdir.py`, `identity.py` | use the seams; snapshots; credentials |
| `workflows/steps.yaml`, `bin/factory-run` | `tracker_commands`, `host_commands`, run-context `host`/`tracker` |
| `guards/check-git-command` | `glab` rules; adapter denied in runs |
| `contract/workspace-contract.md`, `bin/lib/contract.sh`, `templates/` | new fields documented and validated |
| `skills/factory/{implement,code-review,feedback,harvest,merge,product-onboard}` | host-neutral wording |
| `tests/helpers/fake_glab.sh`, `tests/helpers/fake_jira.py` | fakes |
| `tests/githost.test.sh`, `tests/jira.test.sh`, `tests/workflow.test.sh` | new suites |

---

### Task 1: Spike: do signed markers survive a Jira comment?

Decides whether `JiraTracker` wraps markers. Touches a real ticket, so **the owner runs it, or says yes first**.

**Files:**
- Create: `tests/manual/jira-marker-roundtrip.py`

**Interfaces:**
- Produces: a yes/no recorded in `docs/phases/gitlab-jira/design.md` ("Markers" paragraph) that Task 6 reads: `WRAP_MARKERS = False` or `True`.

- [ ] **Step 1:** Write the script. Args: `--site`, `--issue KEY`. Env: `FACTORY_JIRA_EMAIL`, `FACTORY_JIRA_API_TOKEN`, `FACTORY_SIGNING_KEY=spike`. It builds a report marker with `report.build(...)` plus `markers.fmt("claim", step="L2", run="spike", at=...)`, POSTs both as one comment to `/rest/api/2/issue/<KEY>/comment`, GETs it back, prints `ROUNDTRIP OK` if the body is byte-identical and every marker `trusted()`, else prints a diff. Then it DELETEs the comment.
- [ ] **Step 2:** Ask the owner for a test ticket and their yes; run `python3 -I tests/manual/jira-marker-roundtrip.py --site https://<site> --issue <KEY>`.
- [ ] **Step 3:** If not OK, rerun with `--wrap` (body sent as `{noformat}\n<marker>\n{noformat}` per marker, unwrapped on read) and confirm `ROUNDTRIP OK`.
- [ ] **Step 4:** Record the outcome in the design doc's "Markers" paragraph; commit.

```bash
git add tests/manual/jira-marker-roundtrip.py docs/phases/gitlab-jira/design.md
git commit -m "spike: Jira comment marker round-trip"
```

---

### Task 2: Config: labels third column, `host` inference, workflow settings

**Files:**
- Modify: `bin/lib/factory/config.py` (`_ROW`, `parse_labels_doc`, `Workspace.__init__`, new `host_of_repo`)
- Modify: `bin/lib/contract.sh` (`validate_workspace`)
- Modify: `contract/workspace-contract.md` (`repos.yaml` block, "Status labels"), `templates/repos.yaml`, `templates/workspace-skeleton/.factory/labels.md`, `templates/workspace-skeleton/.factory/repos.yaml`
- Test: `tests/workflow.test.sh` (new)

**Interfaces:**
- Produces:
  - `parse_labels_doc(text) -> (labels: dict, found: dict, tracker_status: dict[str, str])`. Third value maps factory status → tracker status name; only non-empty cells. Callers that unpack two values are updated.
  - `Workspace.tracker_status: dict[str, str]`
  - `host_of_repo(repo_cfg: dict) -> "github" | "gitlab"`: `repo_cfg["host"]` if set, else from the URL host (`github.com`, `gitlab.com`), else `ConfigError("repo <name>: set host: (github | gitlab) for <domain>")`.
  - `Workspace.workflow`: `{"intake": str|None, "close": dict|None, "board": dict|None}` from `tracker.intake`, `tracker.close` (None = unset = today's behaviour; `{}` = a person closes), `tracker.board`.
  - `Workspace.repo_pr_ready(name) -> "factory" | "person"` (default `factory`).

- [ ] **Step 1: Write failing tests** in `tests/workflow.test.sh`:
  - `test_labels_two_columns_unchanged`: the skeleton's labels doc parses to the same `labels` as before and `tracker_status == {}`.
  - `test_labels_third_column`: rows `` | `designing` | `designing` | In Progress | `` and `` | `triage` | `needs-triage` | | `` give `tracker_status == {"designing": "In Progress"}`.
  - `test_host_inferred`: `https://github.com/o/r.git` → github; `https://gitlab.com/a/b/c.git` → gitlab; `https://git.example.com/x.git` without `host` → ConfigError naming the domain; with `host: gitlab` → gitlab.
  - `test_workflow_defaults`: a v2 workspace without the settings gives `intake None`, `close None`, `board None`, `repo_pr_ready == "factory"`.
  - `test_validate_rejects_local_intake`: `validate_workspace` fails for `tracker: {type: local, path: t, intake: x}` with "local tracker supports no intake".
- [ ] **Step 2:** `tests/run.sh tests/workflow.test.sh` → FAIL.
- [ ] **Step 3:** Implement. `_ROW` becomes `^\|\s*`([^`]+)`\s*\|\s*`([^`]+)`\s*\|(?:\s*([^|]*?)\s*\|)?`. `validate_workspace` checks: `tracker.type` in `github|local|jira`; `jira` needs `site` and `project`; `local` rejects `intake`, `board` and a non-empty third column; `pr.ready` in `factory|person`; `host` in `github|gitlab`. Document every field in the contract and the templates with `EX` examples.
- [ ] **Step 4:** `tests/run.sh tests/workflow.test.sh tests/workspace-layout.test.sh tests/single-repo.test.sh tests/bootstrap.test.sh` → all PASS.
- [ ] **Step 5:** Commit: `feat(config): labels tracker-status column, repo host, workflow settings`.

---

### Task 3: Git host seam, GitHub moved unchanged

**Files:**
- Create: `bin/lib/factory/githost/{__init__,base,github}.py`; delete `bin/lib/factory/githost.py`
- Modify: `bin/lib/factory/worker.py` (every `githost.` call), `bin/lib/factory/supervisor.py:139`, `bin/factory-step:80`, `bin/lib/factory/workdir.py:29-40`
- Test: `tests/githost.test.sh` (new)

**Interfaces:**
- Produces:
  - `class GitHost`: `pr_info(url) -> dict` (the dict shape of today's `pr_info`), `review_threads(url) -> list`, `unresolved_threads(url) -> list`, `checks_red(info) -> list[str]`, `checks_green(info) -> bool`, `comment(url, body)`, `mark_ready(url)`, `merge(url, head)`, `pr_ref(number) -> str`, `parse_pr_url(url) -> (repo_path: str, number: int) | None`, `search_prs(repo_path, ref) -> list[str]` (URLs), `name: str`.
  - `GitHubHost(GitHost)`: today's functions as methods; `pr_ref(n) = f"refs/pull/{n}/head"`; `linked_prs(repo, number)` kept.
  - `githost.for_url(url) -> GitHost` (by URL host), `githost.for_repo(repo_cfg) -> GitHost` (via `config.host_of_repo`), `githost.GitHostError`.
  - Module aliases in `githost/__init__.py`: `pr_info`, `review_threads`, `unresolved_threads`, `checks_red`, `checks_green`, `comment`, `mark_ready`, `merge`, `linked_prs`, `GOOD`, `BAD` bound to a `GitHubHost()` instance.
  - `workdir.resolve(repo, branch, pr_number=None, pr_ref=None)`: uses `pr_ref` when given, else `refs/pull/<n>/head` as today.

- [ ] **Step 1: Write failing tests** in `tests/githost.test.sh`:
  - `test_for_url_picks_host`: `for_url("https://github.com/o/r/pull/1").name == "github"`, `for_url("https://gitlab.com/g/p/-/merge_requests/2").name == "gitlab"`.
  - `test_module_aliases_kept`: `from factory import githost; githost.linked_prs, githost.pr_info` exist.
  - `test_github_pr_ref`: `GitHubHost().pr_ref(7) == "refs/pull/7/head"`.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Move the code (no logic edits). The worker calls `githost.for_url(u).x(u)`; `_checkout` passes `pr_ref=githost.for_url(url).pr_ref(n)`. `find_prs` keeps the GitHub regex in this task (generalised in Task 7). `GitLabHost` is a stub raising `GitHostError("gitlab: not built yet")` so `for_url` resolves.
- [ ] **Step 4:** `tests/run.sh` (whole suite) → all PASS, no edits to existing tests.
- [ ] **Step 5:** Commit: `refactor(githost): per-host interface, GitHub backend moved unchanged`.

---

### Task 4: GitLab backend

**Files:**
- Modify: `bin/lib/factory/githost/gitlab.py`
- Create: `tests/helpers/fake_glab.sh` (writes a fake `glab` into a bin dir: answers from `$T/glab/*.json` keyed by subcommand, logs argv to `$T/glab.log`)
- Test: `tests/githost.test.sh`

**Interfaces:**
- Consumes: `GitHost` (Task 3).
- Produces: `GitLabHost` implementing every `GitHost` method. `parse_pr_url` regex `^https://gitlab\.com/(.+?)/-/merge_requests/(\d+)`. `pr_ref(n) = f"refs/merge-requests/{n}/head"`. `search_prs(path, ref)`: `glab mr list -R <path> --search <ref> --all --output json`, then keep MRs whose `source_branch` or `title` matches `(?<![A-Za-z0-9])<ref>(?![0-9])`.

Mapping, fixed by the spec:

| Field | From |
|---|---|
| `state` | `opened`→OPEN, `merged`→MERGED, `closed`/`locked`→CLOSED |
| `draft` | `draft` |
| `head`, `base`, `branch` | `sha`, `target_branch`, `source_branch` |
| `mergeable` | CONFLICTING if `has_conflicts` or `detailed_merge_status in ("conflict","need_rebase")`, else MERGEABLE |
| `merge_commit` | `merge_commit_sha` or `squash_commit_sha` |
| `checks` | jobs of `head_pipeline`: `success`/`skipped`/`manual` → SUCCESS/SKIPPED; `failed` with `allow_failure` → NEUTRAL, without → FAILURE; `canceled` → FAILURE (the shared `GOOD`/`BAD` sets stay as they are, so GitHub is unaffected); anything else → PENDING |
| `reviews` | approvals (`glab api projects/:id/merge_requests/:iid/approvals`) → APPROVED; reviewers with `state == "requested_changes"` → CHANGES_REQUESTED |
| `comments` | notes with `system == false`, outside resolvable discussions |
| threads | discussions with a `resolvable` first note; `resolved`; `path`/`line` from `position.new_path`/`new_line` |

`comment` → `glab api -X POST projects/<enc>/merge_requests/<n>/notes` with `{"body": …}` on stdin. `mark_ready` → `glab mr update <n> -R <path> --ready`. `merge` → `glab mr merge <n> -R <path> --squash --sha <head> --yes`.

- [ ] **Step 1: Write failing tests**, all through the fake:
  - `test_gitlab_parse_nested_group`: `parse_pr_url("https://gitlab.com/a/b/c/proj/-/merge_requests/5") == ("a/b/c/proj", 5)`.
  - `test_gitlab_pr_info_shape`: the fixture MR gives the keys `number,url,state,draft,head,base,branch,mergeable,merge_commit,files,checks,reviews,comments`, `state == "OPEN"`, `draft is True`.
  - `test_gitlab_checks`: pipeline jobs `[success, failed+allow_failure, running]` → `checks_green is False`, `checks_red == []`; with all success → green; no pipeline → `checks == []`, green False.
  - `test_gitlab_conflict`: `detailed_merge_status: conflict` → `mergeable == "CONFLICTING"`.
  - `test_gitlab_threads`: one resolved and one open discussion → `unresolved_threads` has one, with its author and body.
  - `test_gitlab_mark_ready_and_merge_argv`: `glab.log` contains `mr update 5 -R a/b/c/proj --ready` and `mr merge 5 -R a/b/c/proj --squash --sha abc --yes`.
  - `test_gitlab_search_prefix`: MRs on branches `ai/EX-12-x` and `ai/EX-123-y`; `search_prs(path, "EX-12")` returns only the first.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement `GitLabHost`.
- [ ] **Step 4:** `tests/run.sh tests/githost.test.sh` → PASS.
- [ ] **Step 5:** Commit: `feat(githost): GitLab backend through glab`.

---

### Task 5: Workflow settings in the tracker base, and on GitHub

**Files:**
- Modify: `bin/lib/factory/trackers/base.py`, `bin/lib/factory/trackers/github.py`, `bin/lib/factory/trackers/local.py`, `bin/lib/factory/supervisor.py:145-155`, `bin/lib/factory/worker.py` (summaries printing `#<id>`)
- Modify: `docs/architecture/B-business-architecture.md` (BR-15 sentence), `docs/architecture/C-data-architecture.md` (§ on labels)
- Test: `tests/workflow.test.sh`

**Interfaces:**
- Consumes: `Workspace.workflow`, `Workspace.tracker_status` (Task 2).
- Produces on `Tracker`:
  - `closes -> bool` property: `self.ws.workflow["close"] != {}`.
  - `ref(tid) -> str`: `"#" + tid` (GitHub, local); Jira overrides to the key.
  - `_list_intake() -> list`: open tickets for L1; base default `self._list_open()`. `list("none")` uses it.
  - `_mirror(tid, status)`: no-op in base; called by `_swap` after the label change when `status in self.ws.tracker_status`; any exception is caught and appended to `self.mirror_log: list[str]`.
  - `close(tid, status)`: when `not self.closes`, only `set_status`.
  - `_num(tid)`: integer after the last `-`, else `int(tid)`, else 0.
- `GitHubTracker`: `_list_intake` adds `--search "<intake>"` to `gh issue list` when intake is set; `_mirror` with `tracker.board` uses `gh project item-list`/`item-add`/`field-list`/`item-edit --single-select-option-id`; `_close` with `close` dict uses `close.get(status)` as `--reason` when set.
- `Supervisor.closed_by_people`: the reopen loop runs only when `self.tracker.closes`.
- The worker records `tracker.mirror_log` lines in the run report summary.

- [ ] **Step 1: Write failing tests** (fake `gh` as in `tests/pipeline.test.sh`):
  - `test_github_no_settings_same_calls`: with no settings, a `list none` + `set-status` + `close` sequence writes exactly today's `gh` argv lines (golden file `tests/helpers/golden/gh-default.log`, captured before the change).
  - `test_github_intake_filter`: `intake: 'assignee:alice'` → the L1 `gh issue list` argv contains `--search assignee:alice`; other statuses' lists don't.
  - `test_github_mirror_sets_project_field`: labels doc maps `designing` → `In Progress`, `board: {project: o/3, field: Status}` → `set-status 1 designing` logs `project item-edit` with the option id of "In Progress".
  - `test_github_mirror_missing_option_logged`: the option doesn't exist → the label is `designing`, exit 0, `mirror_log` names the missing option.
  - `test_close_off_keeps_open`: `close: {}` → `close 1 --status done` sets the label and makes no `issue close` call.
  - `test_supervisor_no_bounce_when_close_off`: an open ticket labelled `done`, updated long ago, with `close: {}` → the supervisor leaves it `done`.
  - `test_num_keys`: `_num("EX-123") == 123`, `_num("42") == 42`.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement. Update BR-15 and the `github.py` docstring to: labels are the state; a product may opt in to the factory writing its tracker's own status as a mirror it never reads.
- [ ] **Step 4:** `tests/run.sh` → all PASS (existing suites unchanged).
- [ ] **Step 5:** Commit: `feat(trackers): per-product intake, status mirror and close for every tracker`.

---

### Task 6: Jira tracker

**Files:**
- Create: `bin/lib/factory/trackers/jira.py`, `trackers/jira/adapter` (copy of the github adapter with `main("jira")`), `tests/helpers/fake_jira.py`
- Modify: `bin/lib/factory/trackers/__init__.py`, `bin/lib/factory/worker.py:21` (`SCRUB`), `bin/lib/factory/identity.py`
- Test: `tests/jira.test.sh` (new)

**Interfaces:**
- Consumes: `Tracker` settings (Task 5); `WRAP_MARKERS` outcome (Task 1).
- Produces: `JiraTracker(Tracker)` with every primitive in the design's Jira table; `ref(tid) = tid`; `_list_intake` ANDs `(<intake>)`; `_mirror` POSTs the transition whose `to.name` equals the mapped status (case-insensitive); `_close` likewise with `close[status]`; `_ensure_label` no-op; `ensure_labels` raises `TrackerError` naming any label with a space. Base URL from `tracker.site`, auth from `FACTORY_JIRA_EMAIL`/`FACTORY_JIRA_API_TOKEN` (missing → `TrackerError("set FACTORY_JIRA_EMAIL and FACTORY_JIRA_API_TOKEN")`). 429 → wait `Retry-After` (cap 30 s), 3 tries. Ticket dict keys as `GitHubTracker._norm`; `state` is `closed` when status category key is `done`.
- `tests/helpers/fake_jira.py PORT DATA_DIR`: stdlib `http.server` implementing search (JQL subset: `project =`, `labels =`, `statusCategory`, `text ~`, and a raw `intake` clause matched by a fixture lookup), issue GET/PUT, comment POST/GET/DELETE, transitions GET/POST, issue POST; logs requests to `DATA_DIR/requests.log`.
- `identity.apply()` maps `FACTORY_GITLAB_TOKEN` → `GITLAB_TOKEN`; `SCRUB` adds `FACTORY_JIRA_EMAIL`, `FACTORY_JIRA_API_TOKEN`, `FACTORY_GITLAB_TOKEN`.

- [ ] **Step 1: Write failing tests** (start the fake on a free port in each test):
  - `test_jira_list_and_get`: two issues, one labelled `designing` → `list designing` returns it with `status == "designing"`.
  - `test_jira_claim_race`: two claims on the same issue from different runs → exactly one `{"won": true}`; the loser's claim comment is deleted.
  - `test_jira_marker_roundtrip_signed`: with `FACTORY_SIGNING_KEY=k`, a `release` writes a marker the next `get` parses as `trusted()`.
  - `test_jira_intake_anded`: `intake: 'sprint in openSprints()'` → the logged JQL for `list none` contains `AND (sprint in openSprints())` and `project = EX`.
  - `test_jira_mirror_transition`: mapping `in-review` → `Validation` → `set-status EX-1 in-review` POSTs the transition id whose target is Validation.
  - `test_jira_mirror_missing_transition`: no such transition → label set, exit 0, `mirror_log` names it.
  - `test_jira_close_off`: `close: {}` → no transition POST on `close --status done`.
  - `test_jira_labels_with_space_refused`: a labels doc mapping `blocked` → `is blocked` → `ensure-labels` exits 1 naming it.
  - `test_jira_creds_scrubbed`: `worker.SCRUB` contains the three new names.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `tests/run.sh tests/jira.test.sh` → PASS.
- [ ] **Step 5:** Commit: `feat(trackers): Jira Cloud tracker over REST v2`.

---

### Task 7: Finding a ticket's PRs on any pairing

**Files:**
- Modify: `bin/lib/factory/worker.py:130-145` (`find_prs`)
- Test: `tests/githost.test.sh`

**Interfaces:**
- Consumes: `GitHost.parse_pr_url`, `GitHost.search_prs`, `Tracker.ref`.
- Produces: `Worker.find_prs(ticket)`: own repos are `(host, repo_path)` pairs from each repo URL; PR URLs in non-marker comments are accepted when `parse_pr_url` matches an own repo on any host; then GitHub tracker + GitHub host keeps `linked_prs`; every other pairing calls `for_repo(r).search_prs(path, tracker.ref(id).lstrip("#"))` per own repo.

- [ ] **Step 1: Write failing tests:**
  - `test_find_prs_jira_gitlab`: Jira ticket `EX-12`, fake glab MRs on `ai/EX-12-fix` and `ai/EX-123-other` → only the first.
  - `test_find_prs_comment_gitlab_url`: a person's comment with an own-repo MR URL is found; another repo's is not.
  - `test_find_prs_github_unchanged`: existing `tests/people.test.sh` passes untouched.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `tests/run.sh tests/githost.test.sh tests/people.test.sh` → PASS.
- [ ] **Step 5:** Commit: `feat(worker): find a ticket's PRs on every tracker and host pairing`.

---

### Task 8: Who un-drafts

**Files:**
- Modify: `bin/lib/factory/worker.py:428-433` (`validate`, L4), `:641-656` (`human_L8`)
- Test: `tests/pipeline.test.sh` (new tests only)

**Interfaces:**
- Consumes: `Workspace.repo_pr_ready(name)` (Task 2).
- Produces: `mark_ready` is called at L4 and in `human_L8` only when `repo_pr_ready(repo_of(ticket)) == "factory"`. `script_L8` (factory merge) is unchanged.

- [ ] **Step 1: Write failing tests:** `test_l4_person_ready_keeps_draft` (a draft PR stays draft: no `pr ready` in `gh.log`) and `test_human_l8_person_ready_hands_over_draft` (status `awaiting-merge`, no `pr ready`).
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `tests/run.sh tests/pipeline.test.sh` → PASS, existing draft tests unchanged.
- [ ] **Step 5:** Commit: `feat(worker): per-repo setting for who un-drafts factory PRs`.

---

### Task 9: What agents see: snapshots, command lists, run context

**Files:**
- Modify: `workflows/steps.yaml` (L2–L7: split `commands`), `bin/factory-run:90-100,125-135`, `bin/lib/factory/worker.py` (`prepare`)
- Test: `tests/factory-run.test.sh`, `tests/pipeline.test.sh` (new tests only)

**Interfaces:**
- Produces:
  - `steps.yaml` per agent step: `commands` (git only), `tracker_commands: {github: [today's gh issue/search entries], local: [], jira: []}`, `host_commands: {github: [today's gh pr/run entries], gitlab: [...]}`. GitLab lists: L4 `glab mr create`, `glab mr view`; L5 `glab mr view`, `glab mr diff`, `glab ci status`, `glab ci view`, `glab mr note`; L6 those plus nothing else; L7 `glab mr view`, `glab mr diff`.
  - `bin/factory-run` adds `tracker_commands[<tracker type>]` and `host_commands[<host of the run's repo>]` to `ALLOWED_COMMANDS`, and prints `- Tracker: <type>` and `- Git host: <host>` in the run context. With no repo, only the tracker's.
  - `Worker.prepare` writes `result_dir/ticket.json` (the `get()` dict) for every agent step, and `result_dir/open-tickets.json` (`[{id,title,labels}]` from `list_all()` plus `list("none")`) for L2 and L7.

- [ ] **Step 1: Write failing tests:**
  - `test_run_allowlist_github_unchanged`: for a GitHub product, the printed allowed commands for each step equal today's list (golden file captured first).
  - `test_run_allowlist_jira_gitlab`: L5 for a Jira+GitLab product lists `glab mr diff`, no `gh` entry, and `- Tracker: jira`.
  - `test_ticket_snapshot_written`: after `prepare` for L3, `ticket.json` has the ticket's id and comments; for L2, `open-tickets.json` exists.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `tests/run.sh tests/factory-run.test.sh tests/pipeline.test.sh` → PASS.
- [ ] **Step 5:** Commit: `feat(runs): per-tracker and per-host command lists, ticket snapshots`.

---

### Task 10: Guards for `glab` and the adapters

**Files:**
- Modify: `guards/check-git-command` (new `check_glab`, `check_glab_in_run`; adapter rule)
- Test: `tests/guards.test.sh` (new tests only)

**Interfaces:**
- Produces: deny rules exactly as the design's "Guards" list. Allowed in runs: `glab mr create` (with `--label`/`--draft`), `glab mr view|diff|note`, `glab ci status|view`, `glab api` GET, `glab api -X POST …/notes`, `glab api -X POST …/merge_requests`. Denied in runs: any `trackers/*/adapter` invocation.

- [ ] **Step 1: Write failing tests:** `test_glab_mr_merge_denied`, `test_glab_mr_approve_denied`, `test_glab_api_merge_denied` (`glab api -X PUT projects/1/merge_requests/2/merge`), `test_glab_label_denied_in_run`, `test_glab_issue_close_denied_in_run`, `test_glab_mr_update_label_denied_in_run`, `test_glab_api_put_denied_in_run`, `test_glab_mr_create_label_allowed_in_run`, `test_glab_api_get_allowed_in_run`, `test_glab_api_post_note_allowed_in_run`, `test_adapter_denied_in_run`, all with `FACTORY_RUN=1` where "in run".
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `tests/run.sh tests/guards.test.sh` → PASS.
- [ ] **Step 5:** Commit: `feat(guards): glab rules and no adapter calls in runs`.

---

### Task 11: Host-neutral skills, onboarding and docs

**Files:**
- Modify: `skills/factory/{implement,code-review,feedback,harvest,merge}/SKILL.md`, `skills/factory/product-onboard/{SKILL,INTERVIEW}.md`, `skills/factory/product-next/SKILL.md`, `docs/README.md` (rows for `phases/gitlab-jira/`), `docs/phases/phase-1/build.md` (what's open)
- Test: `tests/skills.test.sh`, `tests/docs.test.sh`, `tests/genericity.test.sh`

**Interfaces:**
- Produces: skills say "PR (MR on GitLab)" and point at the run context's "Allowed commands" instead of naming `gh pr …`; ticket reads point at `ticket.json` / `open-tickets.json` with `gh issue view` kept as a GitHub alternative. `product-onboard` recon gets the GitLab and Jira equivalents and asks about intake, status mapping, close and `pr.ready` in Round A.

- [ ] **Step 1:** Add `test_step_skills_host_neutral` to `tests/skills.test.sh`: no step skill names `gh pr` or `gh issue` without "on GitHub" in the same line.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Edit the skills and docs.
- [ ] **Step 4:** `tests/run.sh` → all PASS (genericity suite confirms no product facts in the factory).
- [ ] **Step 5:** Commit: `docs(skills): host-neutral step skills; onboarding asks about the ticket flow`.

---

### Task 12: End to end on three pairings

**Files:**
- Test: `tests/pipeline.test.sh` (new tests only)

- [ ] **Step 1: Write the tests**, each walking one ticket L1 → L2 → L3 → L4 → L5 (approve) → human L8 → (a person merges in the fake) → L7 with fake agents:
  - `test_e2e_jira_gitlab`: fake Jira + fake glab, labels doc maps `designing` → In Progress and `in-review` → Validation, `close: {}`, `pr.ready: person`. Asserts: the Jira transitions log shows In Progress then Validation; the MR is never un-drafted; the ticket ends `done` and still open in Jira.
  - `test_e2e_jira_github`: fake Jira + fake gh, no mirror. Asserts the PR is found by branch name and the ticket ends `done`.
  - `test_e2e_github_gitlab`: GitHub tracker + fake glab.
- [ ] **Step 2:** Run → anything failing points at a task's gap; fix it in that task's files.
- [ ] **Step 3:** `tests/run.sh` → all PASS.
- [ ] **Step 4:** Commit: `test(pipeline): end to end on Jira+GitLab, Jira+GitHub, GitHub+GitLab`.

---

## After the plan (not part of it)

Tag a factory release, then re-map `hub-ai-skills` with `product-onboard` to contract v2, writing its intake filter, status mapping, `close: {}` and `pr.ready: person` into its own `.factory/`.
