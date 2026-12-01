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
  assert_eq "{}" "$(_py "
t = open('$FACTORY_ROOT/templates/workspace-skeleton/.factory/labels.md').read()
labels, found, ts = config.parse_labels_doc(t)
print(ts)")"
  assert_eq "needs-triage size:XS" "$(_py "
t = open('$FACTORY_ROOT/templates/workspace-skeleton/.factory/labels.md').read()
labels, found, ts = config.parse_labels_doc(t)
print(labels['triage'], labels['size:XS'])")"
  assert_eq "{}" "$(_py "print(config.Workspace('$D').tracker_status)")"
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
  assert_eq "github" "$(_py "print(config.host_of_repo({'name':'r','url':'https://github.com/o/r.git'}))")"
  assert_eq "gitlab" "$(_py "print(config.host_of_repo({'name':'r','url':'https://gitlab.com/a/b/c.git'}))")"
  assert_eq "gitlab" "$(_py "print(config.host_of_repo({'name':'r','url':'https://git.example.com/x.git','host':'gitlab'}))")"
  local out; out="$(_py "config.host_of_repo({'name':'r','url':'https://git.example.com/x.git'})" 2>&1 || true)"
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
  sed -i 's/^| `designing` | `designing` |/| `designing` | `designing` | In Progress |/' "$D/.factory/labels.md"
  assert_contains "$(validate_workspace "$D" || true)" "local tracker supports no tracker status column"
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
