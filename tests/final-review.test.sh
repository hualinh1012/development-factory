#!/usr/bin/env bash
# Regression tests for the gitlab-jira branch's final whole-branch review findings.
# Helpers of other suites are sourced inside each test, so their tests are not collected here.

_pipe() { source "$FACTORY_ROOT/tests/pipeline.test.sh"; _setup; }   # local tracker sample product, A, STEP, SUP
_close_off() { yq -i '.tracker.close = {}' "$WS/.factory/repos.yaml"; }
_lpy() {  # _lpy <code>: python with the factory package importable
  python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib')
$1"
}

# ---------------------------------------------------------------- 1: close: {} and finished tickets

_gh_close_off() {  # a GitHub-tracker workspace in $D with close: {} (the local tracker always closes)
  T="$(mktmp)"; D="$T/products/p"
  export FACTORY_PRODUCTS_DIR="$T/products" FACTORY_RUNS_DIR="$T/runs" FACTORY_WORK_DIR="$T/work"
  unset FACTORY_SIGNING_KEY FACTORY_DASHBOARD_URL
  fake_gh_issues "$T/bin"; gh_workspace "$D"
  export PATH="$T/bin:$PATH"
  yq -i '.tracker.close = {}' "$D/.factory/repos.yaml"
  G=("$FACTORY_ROOT/trackers/github/adapter" --workspace "$D")
}

test_close_off_fingerprint_dedupe_ignores_done_ticket() {
  source "$FACTORY_ROOT/tests/helpers/fake_gh_issues.sh"; _gh_close_off
  local fp; fp="$(_lpy "from factory.trackers import base; print(base.fingerprint_hash('repo:api|test:t1'))")"
  jq --arg fp "$fp" '[{number: 1, title: "a", labels: ["done"], state: "OPEN",
    body: ("x
<!-- factory:fingerprint value=" + $fp + " -->")}]' -n > "$T/gh/issues.json"
  "${G[@]}" close 1 --status done >/dev/null
  assert_eq "done open" "$("${G[@]}" get 1 | jq -r '.status + " " + .state')"
  assert_eq 0 "$("${G[@]}" find --fingerprint 'repo:api|test:t1' | jq length)"
  # the recurrence gets a ticket of its own
  assert_eq "('9', True)" "$(_lpy "
from factory import config, trackers
tr = trackers.load(config.Workspace('$D'))
tr._create = lambda title, body, labels: '9'
print(tr.create('b', 'x', fingerprint='repo:api|test:t1'))")"
  # while the same ticket, still live, dedupes
  jq '.[0].labels = ["triage"]' "$T/gh/issues.json" > "$T/i" && mv "$T/i" "$T/gh/issues.json"
  assert_eq 1 "$("${G[@]}" find --fingerprint 'repo:api|test:t1' | jq length)"
}

test_close_off_l1_title_duplicate_of_done_ticket_is_new() {
  source "$FACTORY_ROOT/tests/helpers/fake_gh_issues.sh"; _gh_close_off
  echo '[{"number": 1, "title": "Add CSV export", "labels": ["done"], "state": "OPEN", "createdAt": "2020-01-01T00:00:00Z"},
         {"number": 2, "title": "add csv export!", "labels": [], "state": "OPEN", "createdAt": "2020-02-01T00:00:00Z"}]' > "$T/gh/issues.json"
  "$FACTORY_ROOT/bin/factory-step" L1 p >/dev/null
  assert_eq triage "$("${G[@]}" get 2 | jq -r .status)"
}

test_close_off_done_blocker_unblocks_dependant() {
  source "$FACTORY_ROOT/tests/helpers/fake_gh_issues.sh"; _gh_close_off
  local rep='<!-- factory:report {"blocked_by":["3"],"label_after":"blocked","run":"r","step":"L3"} -->'
  jq --arg r "$rep" -n '[{number: 2, title: "dependent", labels: ["blocked"], state: "OPEN",
      comments: [{body: $r, url: "https://github.com/o/r/issues/2#issuecomment-9", author: {login: "f"},
                  createdAt: "2026-01-01T00:00:00Z"}]},
    {number: 3, title: "blocker", labels: ["ready-for-agent"], state: "OPEN"}]' > "$T/gh/issues.json"
  "$FACTORY_ROOT/bin/factory-supervise" p >/dev/null
  assert_eq blocked "$("${G[@]}" get 2 | jq -r .status)"
  "${G[@]}" close 3 --status done >/dev/null
  assert_eq "done open" "$("${G[@]}" get 3 | jq -r '.status + " " + .state')"
  "$FACTORY_ROOT/bin/factory-supervise" p >/dev/null
  assert_eq ready-for-agent "$("${G[@]}" get 2 | jq -r .status)"
}

# ---------------------------------------------------------------- 2: Jira mirror never lands in Done for a live status

test_jira_mirror_refuses_done_category_for_live_status() {
  source "$FACTORY_ROOT/tests/jira.test.sh"; _jira; _transitions
  sed -i 's/^| `in-review` | `in-review` | *|/| `in-review` | `in-review` | Done |/' "$D/.factory/labels.md"
  local err; err="$("${J[@]}" set-status EX-1 in-review 2>&1 >/dev/null)"
  assert_contains "$err" "Done category"
  assert_not_contains "$(cat "$JD/requests.log")" "POST /rest/api/2/issue/EX-1/transitions"
  assert_eq "in-review open" "$("${J[@]}" get EX-1 | jq -r '.status + " " + .state')"
}

test_jira_mirror_allows_done_category_for_done() {
  source "$FACTORY_ROOT/tests/jira.test.sh"; _jira; _transitions
  sed -i 's/^| `done` | `done` | *|/| `done` | `done` | Done |/' "$D/.factory/labels.md"
  "${J[@]}" set-status EX-1 done >/dev/null
  assert_contains "$(grep 'POST /rest/api/2/issue/EX-1/transitions' "$JD/requests.log")" '"id": "41"'
}

# ---------------------------------------------------------------- 3: factory-run scrubs every worker secret

test_factory_run_scrubs_jira_and_gitlab_secrets() {
  source "$FACTORY_ROOT/tests/factory-run.test.sh"; _setup
  cat > "$T/bin/claude" <<SH
#!/usr/bin/env bash
env > "$T/claude.env"
SH
  FACTORY_JIRA_EMAIL=jmail FACTORY_JIRA_API_TOKEN=jtok FACTORY_GITLAB_TOKEN=gltok FACTORY_SIGNING_KEY=s3cret \
    "$FR" --agent claude --step L4 --ticket 7 hold/api
  local e; e="$(cat "$T/claude.env")"
  assert_not_contains "$e" "jmail"; assert_not_contains "$e" "jtok"; assert_not_contains "$e" "gltok"
  assert_not_contains "$e" "s3cret"
  # the list is worker.SCRUB, not a copy in the script
  assert_contains "$(cat "$FACTORY_ROOT/bin/factory-run")" "worker.SCRUB"
}

# ---------------------------------------------------------------- 4: pr.ready reaches the run

test_run_context_names_pr_ready() {
  source "$FACTORY_ROOT/tests/factory-run.test.sh"; _setup
  _ready() { FACTORY_WORK_DIR="$T/work" "$FR" --context-only --step L4 --ticket 7 --run r-p hold/api | sed -n 's/^- PR ready: //p'; }
  assert_eq factory "$(_ready)"
  yq -i '.repos[0].pr = {"ready": "person"}' "$WS/.factory/repos.yaml"
  assert_eq person "$(_ready)"
}

test_implement_skill_drafts_only_for_person() {
  local rules; rules="$(sed -n '/^## Factory rules/,/^Implement the work/p' "$FACTORY_ROOT/skills/mattpocock/implement/SKILL.md")"
  assert_contains "$rules" "PR ready"
  assert_contains "$rules" "gh pr create --draft"
  assert_contains "$rules" "without \`--draft\`"
}

# ---------------------------------------------------------------- 5: numeric refs on GitLab

test_gitlab_numeric_ref_matches_hash_title_or_branch_segment() {
  source "$FACTORY_ROOT/tests/githost.test.sh"; _gl_setup
  echo '[{"web_url":"u1","source_branch":"x","title":"Fix #12 export"},
         {"web_url":"u2","source_branch":"release-12","title":"Bump to 1.12"},
         {"web_url":"u3","source_branch":"12-fix","title":"t"},
         {"web_url":"u4","source_branch":"ai/12_x","title":"t"},
         {"web_url":"u5","source_branch":"y","title":"Fix #120"},
         {"web_url":"u6","source_branch":"ai/120-x","title":"12 things"}]' > "$T/glab/mr_list.json"
  assert_eq "u1 u3 u4" "$(_gl 'print(*h.search_prs("a/b/c/proj", "#12"))')"
  assert_contains "$(cat "$T/glab.log")" "mr list -R a/b/c/proj --search 12 --all"
}

test_find_prs_passes_hash_ref_to_gitlab() {
  source "$FACTORY_ROOT/tests/githost.test.sh"; _gl_setup
  printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/bin/gh"; chmod +x "$T/bin/gh"
  echo '[{"web_url":"https://gitlab.com/a/b/c/proj/-/merge_requests/1","source_branch":"release-12","title":"Bump to 1.12"},
         {"web_url":"https://gitlab.com/a/b/c/proj/-/merge_requests/2","source_branch":"12-fix","title":"t"}]' > "$T/glab/mr_list.json"
  assert_eq "https://gitlab.com/a/b/c/proj/-/merge_requests/2" "$(_fp local '{"id":"12","comments":[]}')"
}

# ---------------------------------------------------------------- 6: a review with no time blocks a factory merge

test_l8_review_without_time_blocks_merge() {
  source "$FACTORY_ROOT/tests/pipeline.test.sh"
  POLICY=$'policy_version: 1\nsteps:\n  L8: {mode: factory}' _setup; _fake_gh
  export FACTORY_SIGNING_KEY=k1
  local id; id="$(_l8_ticket)"
  _pr_json "$(_signed_verdict)"
  _edit_pr '.reviews = [{author: {login: "ann"}, state: "CHANGES_REQUESTED", body: "", submittedAt: null}]'
  "$STEP" L8 sample >/dev/null
  assert_eq awaiting-merge "$(_status "$id")"
  assert_contains "$("${A[@]}" get "$id" | jq -r '.comments[-1].body')" "ann requested changes"
  assert_not_contains "$(cat "$T/gh.log")" "pr merge"
}

# ---------------------------------------------------------------- 7: supervisor mirror log stays with its ticket

test_supervisor_drains_stale_mirror_log() {
  _pipe
  local id; id="$(_new t)"
  local out; out="$(_lpy "
from factory import supervisor
s = supervisor.Supervisor('sample')
s.tracker.mirror_log.append('Tracker status not mirrored for #99: stale')
s._act(s.tracker.get('$id'), 'none', 'triage', 'mine')
print(repr(s.actions[-1]['why']), s.tracker.mirror_log)" 2>/dev/null)"
  assert_eq "'mine' []" "$out"
}

# ---------------------------------------------------------------- 8b: gh project denied in runs

test_gh_project_denied_in_runs() {
  FACTORY_RUN=1 assert_exit 2 "$FACTORY_ROOT/guards/check-git-command" "gh project item-edit --id x --field-id y"
  FACTORY_RUN=1 assert_exit 2 "$FACTORY_ROOT/guards/check-git-command" "gh project list --owner o"
  FACTORY_RUN=1 assert_exit 2 "$FACTORY_ROOT/guards/check-git-command" \
    "gh api graphql -f query='mutation { updateProjectV2ItemFieldValue(input: {}) { clientMutationId } }'"
  FACTORY_RUN=1 assert_exit 0 "$FACTORY_ROOT/guards/check-git-command" "gh pr view 1"
}

# ---------------------------------------------------------------- 8c: the dashboard writes ids as the tracker does

test_dashboard_uses_tracker_ref() {
  local out; out="$(FACTORY_DASHBOARD_QUIET=1 python3 -I -c "
import sys, threading, urllib.request
sys.path.insert(0, '$FACTORY_ROOT/dashboard')
import app
from http.server import ThreadingHTTPServer
class Jira:
    def ref(self, tid): return str(tid)
v = app.View(['j', 'g'])
v.trackers['j'] = Jira()
v.products['j'] = {'tickets': {'EX-123': {'id': 'EX-123', 'title': 'jt', 'status': 'needs-human', 'reports': []}}}
v.products['g'] = {'tickets': {'7': {'id': '7', 'title': 'gt', 'status': 'needs-human', 'reports': []}}}
srv = ThreadingHTTPServer(('127.0.0.1', 0), app.make_handler(v))
threading.Thread(target=srv.serve_forever, daemon=True).start()
base = 'http://127.0.0.1:%d' % srv.server_address[1]
print(urllib.request.urlopen(base + '/needs').read().decode())
print(urllib.request.urlopen(base + '/t/j/EX-123').read().decode())
srv.shutdown()")"
  assert_contains "$out" ">EX-123</a>"
  assert_contains "$out" ">#7</a>"
  assert_contains "$out" "EX-123 jt"
  assert_not_contains "$out" "#EX-123"
}
