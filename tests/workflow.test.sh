#!/usr/bin/env bash
# Config: the labels doc's tracker-status column, a repo's git host and the per-product workflow settings.

_py() {  # _py <code>: run python with the factory's config module imported
  python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib'); from factory import config
$1"
}

_ws() {  # a v2 workspace in $D with one repo
  T="$(mktmp)"; D="$T/products/p"
  export FACTORY_PRODUCTS_DIR="$T/products"
  make_v2_workspace "$D" '[{"name":"api","url":"https://github.com/o/r.git","branch":"main"}]'
  source "$FACTORY_ROOT/bin/lib/contract.sh"
}

test_labels_two_columns_unchanged() {
  _ws
  # a pure two-column doc: a row with trailing text and no closing pipe, one with trailing spaces
  local doc="$T/two.md"
  printf '%s\n' '| Factory status | Label |' '|---|---|' '| `triage` | `needs-me` |' '| `designing` | `designing` | note' '| `S` | `size:small` |   ' > "$doc"
  assert_eq "needs-me designing size:small {} {'triage': 'needs-me', 'designing': 'designing', 'S': 'size:small'}" "$(_py "
labels, found, ts = config.parse_labels_doc(open('$doc').read())
print(labels['triage'], labels['designing'], labels['size:S'], ts, found)")"
  assert_eq "{}" "$(_py "print(config.Workspace('$D').tracker_status)")"
}

test_labels_third_column_needs_tracker_status_header() {
  local a="$(mktmp)/a.md" b="$(mktmp)/b.md"
  printf '%s\n' '| Factory status | Label | Notes |' '|---|---|---|' '| `designing` | `designing` | some description |' > "$a"
  printf '%s\n' '| Factory status | Label | ` tracker STATUS ` |' '|---|---|---|' '| `designing` | `designing` | In Progress |' > "$b"
  assert_eq "{}" "$(_py "print(config.parse_labels_doc(open('$a').read())[2])")"
  assert_eq "{'designing': 'In Progress'}" "$(_py "print(config.parse_labels_doc(open('$b').read())[2])")"
}

test_labels_third_column() {
  assert_eq "{'designing': 'In Progress'}" "$(_py "
t = '''| Factory status | Label | Tracker status |
|---|---|---|
| \`designing\` | \`designing\` | In Progress |
| \`triage\` | \`needs-triage\` | |
'''
labels, found, ts = config.parse_labels_doc(t)
print(ts)")"
}

test_host_inferred() {
  # Code is built outside $(...): bash 3.2 brace-expands {a,b} in "..." nested in $(...).
  local gh="print(config.host_of_repo({'name':'r','url':'https://github.com/o/r.git'}))"
  local gl="print(config.host_of_repo({'name':'r','url':'https://gitlab.com/a/b/c.git'}))"
  local set="print(config.host_of_repo({'name':'r','url':'https://git.example.com/x.git','host':'gitlab'}))"
  local unset="config.host_of_repo({'name':'r','url':'https://git.example.com/x.git'})"
  assert_eq "github" "$(_py "$gh")"
  assert_eq "gitlab" "$(_py "$gl")"
  assert_eq "gitlab" "$(_py "$set")"
  local out; out="$(_py "$unset" 2>&1 || true)"
  assert_contains "$out" "repo r: set host: (github | gitlab) for git.example.com"
}

test_workflow_defaults() {
  _ws
  assert_eq "None None None factory" "$(_py "
w = config.Workspace('$D')
print(w.workflow['intake'], w.workflow['close'], w.workflow['board'], w.repo_pr_ready('api'))")"
}

test_workflow_settings_read() {
  _ws
  yq -i '.tracker.intake = "x" | .tracker.close = {} | .tracker.board = {"project":"o/1","field":"Status"} | .repos[0].pr = {"ready":"person"}' "$D/.factory/repos.yaml"
  assert_eq "x {} {'project': 'o/1', 'field': 'Status'} person" "$(_py "
w = config.Workspace('$D')
print(w.workflow['intake'], w.workflow['close'], w.workflow['board'], w.repo_pr_ready('api'))")"
}

test_validate_rejects_local_intake() {
  _ws
  assert_eq "" "$(validate_workspace "$D")"
  yq -i '.tracker.intake = "x"' "$D/.factory/repos.yaml"
  assert_contains "$(validate_workspace "$D" || true)" "local tracker supports no intake"
}

test_validate_rejects_local_board_and_status_column() {
  _ws
  yq -i '.tracker.board = {"project":"o/1"}' "$D/.factory/repos.yaml"
  assert_contains "$(validate_workspace "$D" || true)" "local tracker supports no board"
  yq -i 'del(.tracker.board)' "$D/.factory/repos.yaml"
  sed_i 's/^| `designing` | `designing` | *|/| `designing` | `designing` | In Progress |/' "$D/.factory/labels.md"
  assert_contains "$(validate_workspace "$D" || true)" "local tracker supports no tracker status column"
  sed_i 's/| Tracker status |/| Notes |/' "$D/.factory/labels.md"
  assert_eq "" "$(validate_workspace "$D" || true)"
}

test_validate_jira_github_and_repo_fields() {
  _ws
  yq -i '.tracker = {"type":"jira","site":"https://example.atlassian.net"}' "$D/.factory/repos.yaml"
  assert_contains "$(validate_workspace "$D" || true)" "tracker.project is required for a jira tracker"
  yq -i '.tracker.project = "EX"' "$D/.factory/repos.yaml"
  assert_eq "" "$(validate_workspace "$D")"
  yq -i '.tracker = {"type":"jira","project":"EX"}' "$D/.factory/repos.yaml"
  assert_contains "$(validate_workspace "$D" || true)" "tracker.site is required for a jira tracker"
  yq -i '.tracker = {"type":"local","path":"t"} | .repos[0].pr = {"ready":"nobody"} | .repos[0].host = "bitbucket"' "$D/.factory/repos.yaml"
  local out; out="$(validate_workspace "$D" || true)"
  assert_contains "$out" "repos[0].pr.ready 'nobody' is not factory|person"
  assert_contains "$out" "repos[0].host 'bitbucket' is not github|gitlab"
}

# ---- workflow settings on the GitHub tracker, through tests/helpers/fake_gh_issues.sh
source "${FACTORY_ROOT:-$(dirname "${BASH_SOURCE[0]}")/..}/tests/helpers/fake_gh_issues.sh"

_gh() {  # a GitHub-tracker workspace in $D and a fake gh on PATH; G runs its adapter
  T="$(mktmp)"; D="$T/products/p"
  export FACTORY_PRODUCTS_DIR="$T/products" FACTORY_RUNS_DIR="$T/runs" FACTORY_WORK_DIR="$T/work"
  unset FACTORY_SIGNING_KEY FACTORY_DASHBOARD_URL
  fake_gh_issues "$T/bin"; gh_workspace "$D"
  export PATH="$T/bin:$PATH"
  G=("$FACTORY_ROOT/trackers/github/adapter" --workspace "$D")
}

_gh_py() {  # _gh_py <code>: python with tr = the workspace's GitHub tracker
  python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib'); from factory import config, trackers
tr = trackers.load(config.Workspace('$D'))
$1"
}

_board() {  # labels doc maps designing -> In Progress; board o/3, field Status with options
  sed_i 's/^| `designing` | `designing` | *|/| `designing` | `designing` | In Progress |/' "$D/.factory/labels.md"
  yq -i '.tracker.board = {"project": "o/3", "field": "Status"}' "$D/.factory/repos.yaml"
  echo '{"fields": [{"id": "F_title", "name": "Title"}, {"id": "F_st", "name": "Status", "options": [{"id": "O_todo", "name": "Todo"}, {"id": "O_prog", "name": "In Progress"}]}]}' > "$T/gh/fields.json"
}

test_github_no_settings_same_calls() {
  _gh
  "${G[@]}" list --status none >/dev/null
  "${G[@]}" set-status 1 designing >/dev/null
  "${G[@]}" close 1 --status done >/dev/null
  assert_eq "$(cat "$FACTORY_ROOT/tests/helpers/golden/gh-default.log")" "$(cat "$T/gh.log")"
}

test_github_intake_filter() {
  _gh
  yq -i '.tracker.intake = "assignee:alice"' "$D/.factory/repos.yaml"
  assert_eq 1 "$("${G[@]}" list --status none | jq length)"
  assert_contains "$(grep '^issue list' "$T/gh.log")" "--search assignee:alice"
  : > "$T/gh.log"
  "${G[@]}" list --status triage >/dev/null
  assert_not_contains "$(cat "$T/gh.log")" "--search"
}

test_github_mirror_sets_project_field() {
  _gh; _board
  echo '{"items": [{"id": "PVTI_9", "content": {"number": 1, "repository": "o/r", "type": "Issue"}}]}' > "$T/gh/items.json"
  "${G[@]}" set-status 1 designing >/dev/null
  assert_contains "$(cat "$T/gh.log")" "project item-edit --id PVTI_9 --project-id PVT_1 --field-id F_st --single-select-option-id O_prog"
  assert_not_contains "$(cat "$T/gh.log")" "item-add"
  # an issue not on the board yet is added first
  echo '{"items": []}' > "$T/gh/items.json"; : > "$T/gh.log"
  "${G[@]}" set-status 1 triage >/dev/null; "${G[@]}" set-status 1 designing >/dev/null
  assert_contains "$(cat "$T/gh.log")" "project item-add 3 --owner o --url https://github.com/o/r/issues/1 --format json"
  assert_contains "$(cat "$T/gh.log")" "project item-edit --id PVTI_new"
  # statuses without a tracker status touch no board
  assert_eq 1 "$(grep -c 'item-edit' "$T/gh.log")"
}

test_github_mirror_missing_option_logged() {
  _gh; _board
  sed_i 's/| In Progress |/| Doing |/' "$D/.factory/labels.md"
  local out; out="$(_gh_py "
tr.set_status('1', 'designing')
print(tr._get('1')['labels'], tr.mirror_log)")"
  assert_contains "$out" "['designing']"
  assert_contains "$out" "Doing"
  assert_not_contains "$(cat "$T/gh.log")" "item-edit"
  # a failing gh is logged too, and the adapter still exits 0
  sed_i 's/| Doing |/| In Progress |/' "$D/.factory/labels.md"
  touch "$T/gh/fail_item-edit"
  "${G[@]}" set-status 1 triage >/dev/null
  assert_exit 0 "${G[@]}" set-status 1 designing
  assert_eq designing "$("${G[@]}" get 1 | jq -r .status)"
}

test_close_off_keeps_open() {
  _gh
  yq -i '.tracker.close = {}' "$D/.factory/repos.yaml"
  "${G[@]}" close 1 --status done >/dev/null
  assert_eq "done open" "$("${G[@]}" get 1 | jq -r '.labels[0] + " " + .state')"
  assert_not_contains "$(cat "$T/gh.log")" "issue close"
}

test_github_close_reasons() {
  _gh
  yq -i '.tracker.close = {"wontfix": "duplicate"}' "$D/.factory/repos.yaml"
  "${G[@]}" close 1 --status wontfix >/dev/null
  assert_contains "$(cat "$T/gh.log")" "issue close 1 -R o/r --reason duplicate"
}

test_supervisor_no_bounce_when_close_off() {
  _gh
  yq -i '.tracker.close = {}' "$D/.factory/repos.yaml"
  "${G[@]}" set-status 1 done >/dev/null
  "$FACTORY_ROOT/bin/factory-supervise" p >/dev/null
  assert_eq done "$("${G[@]}" get 1 | jq -r .status)"
  # with close unset, the same ticket counts as reopened
  yq -i 'del(.tracker.close)' "$D/.factory/repos.yaml"
  "$FACTORY_ROOT/bin/factory-supervise" p >/dev/null
  assert_eq triage "$("${G[@]}" get 1 | jq -r .status)"
}

test_num_keys() {
  assert_eq "123 42 0 #7" "$(python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib')
from factory.trackers import base
print(base._num('EX-123'), base._num('42'), base._num('x'), base.Tracker(None).ref('7'))")"
}

test_worker_reports_mirror_failures() {
  _gh; _board
  rm "$T/gh/fields.json"     # no Status field: every mirror fails
  sed_i 's/^| `intake` | `intake` | *|/| `intake` | `intake` | Todo |/' "$D/.factory/labels.md"
  "$FACTORY_ROOT/bin/factory-step" L1 p >/dev/null
  assert_eq triage "$("${G[@]}" get 1 | jq -r .status)"
  assert_contains "$("${G[@]}" get 1 | jq -r '.comments[-1].body')" "Tracker status not mirrored"
}

test_adapter_prints_mirror_failures() {
  _gh; _board
  sed_i 's/| In Progress |/| Doing |/' "$D/.factory/labels.md"
  local err; err="$("${G[@]}" set-status 1 designing 2>&1 >/dev/null)"
  assert_contains "$err" "tracker: Tracker status not mirrored for #1"
  assert_contains "$err" "has no option 'Doing'"
}
