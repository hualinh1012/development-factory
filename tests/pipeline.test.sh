#!/usr/bin/env bash
# Pull pipeline (architecture 1.0): tracker adapter, claim protocol, step worker, supervisor.
# Everything runs against the local tracker, fake agents and a fake `gh`. No network.

STEP="$FACTORY_ROOT/bin/factory-step"
SUP="$FACTORY_ROOT/bin/factory-supervise"

_setup() {
  T="$(mktmp)"
  export FACTORY_PRODUCTS_DIR="$T/products" FACTORY_RUNS_DIR="$T/runs" FACTORY_WORK_DIR="$T/work"
  unset FACTORY_SIGNING_KEY FACTORY_DASHBOARD_URL
  WS="$T/products/sample"
  make_v2_workspace "$WS" '[{"name":"api","url":"file:///x","branch":"main","commands":{"test":"true","e2e":"true"}}]' \
    "${POLICY:-policy_version: 1}"
  make_repo "$WS/repos/api"
  fake_agent "$T/bin"
  export PATH="$T/bin:$PATH"
  A=("$FACTORY_ROOT/trackers/local/adapter" --workspace "$WS")
}

_new() { printf '%s\n' "${2:-body}" > "$T/body.md"; "${A[@]}" create --title "$1" --body-file "$T/body.md" | jq -r .id; }
_labels() { "${A[@]}" get "$1" | jq -r '.labels | join(",")'; }
_status() { "${A[@]}" get "$1" | jq -r '.status'; }
_set() { "${A[@]}" set-status "$1" "$2" >/dev/null; }
_step() { "$STEP" "$@" --agent claude; }
_reports() { "${A[@]}" get "$1" | jq -r '[.comments[].body | select(test("factory:report"))] | length'; }
# _ticket_json <id> <jq filter>: edit a local ticket file in place
_ticket_json() { local f="$WS/tickets/$1.json"; jq "$2" "$f" > "$f.tmp" && mv "$f.tmp" "$f"; }

# fake gh: `pr view` prints $T/pr.json; other pr commands are logged to $T/gh.log
_fake_gh() {
  cat > "$T/bin/gh" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$T/gh.log"
if [[ "\$1 \$2" == "pr view" ]]; then cat "$T/pr.json"; exit 0; fi
if [[ "\$1 \$2" == "pr comment" ]]; then cat >> "$T/pr-comments.txt"; exit 0; fi
if [[ "\$1 \$2" == "api graphql" ]]; then
  if [[ -f "$T/threads.json" ]]; then cat "$T/threads.json"
  else echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[]}}}}}'; fi
  exit 0
fi
exit 0
SH
  chmod +x "$T/bin/gh"
}

# ---------------------------------------------------------------- tracker adapter

test_tracker_create_dedupes_by_fingerprint() {
  _setup
  printf 'x\n' > "$T/b"
  assert_eq true "$("${A[@]}" create --title a --body-file "$T/b" --fingerprint 'repo:api|test:t1' | jq -r .created)"
  local rc=0; "${A[@]}" create --title b --body-file "$T/b" --fingerprint 'repo:api|test:t1' >/dev/null || rc=$?
  assert_eq 4 "$rc"
  assert_eq 1 "$("${A[@]}" find --fingerprint 'repo:api|test:t1' | jq length)"
}

test_tracker_labels_from_workspace_map() {
  _setup
  local id; id="$(_new t)"
  _set "$id" triage
  assert_eq needs-triage "$(_labels "$id")"
  assert_eq triage "$(_status "$id")"
  assert_eq "$id" "$("${A[@]}" list --status triage | jq -r '.[0].id')"
}

test_two_labels_is_in_transition_and_skipped() {
  _setup
  local id; id="$(_new t)"
  _ticket_json "$id" '.labels = ["needs-triage","ready-for-agent"]'
  assert_eq true "$("${A[@]}" get "$id" | jq .in_transition)"
  assert_eq 0 "$("${A[@]}" list --status triage | jq length)"
}

test_claim_is_won_once_under_contention() {
  _setup
  local id; id="$(_new t)"; _set "$id" planned
  local i
  for i in 1 2 3 4 5 6; do
    ( "${A[@]}" claim "$id" --from planned --to implementing --step L4 --run "r-$i" >/dev/null 2>&1 && echo "r-$i" >> "$T/won" ) &
  done
  wait
  assert_eq 1 "$(wc -l < "$T/won" | tr -d ' ')"
  assert_eq implementing "$(_status "$id")"
  assert_eq 1 "$("${A[@]}" get "$id" | jq '[.comments[] | select(.body | test("factory:claim"))] | length')"
}

# ---------------------------------------------------------------- step worker

test_full_front_of_pipeline() {
  _setup
  local id; id="$(_new "CSV export")"
  assert_eq triage "$("$STEP" L1 sample | jq -r .label)"
  FAKE_RESULT='{"label":"ready-for-agent","summary":"Ready.","repo":"api","size":"S"}' _step L2 sample >/dev/null
  assert_eq "size:S,ready-for-agent" "$(_labels "$id")"
  FAKE_ARGV="$T/argv" FAKE_RESULT='{"label":"planned","summary":"Design.","design":{"complexity":"high","open_points":1}}' \
    _step L3 sample >/dev/null
  assert_contains "$(cat "$T/argv")" "--model"$'\n'"opus"
  FAKE_ARGV="$T/argv" FAKE_RESULT='{"label":"in-review","summary":"PR.","links":{"pr":"local/1"}}' _step L4 sample >/dev/null
  assert_contains "$(cat "$T/argv")" "--model"$'\n'"opus"   # L4 tier from L3's high complexity
  assert_eq in-review "$(_status "$id")"
  assert_eq 4 "$(_reports "$id")"
  assert_eq 4 "$(cat "$T"/runs/*.jsonl | wc -l | tr -d ' ')"
}

test_l1_closes_exact_duplicate() {
  _setup
  local a b; a="$(_new "Add CSV export")"; b="$(_new "add csv export!")"
  "$STEP" L1 sample >/dev/null; "$STEP" L1 sample >/dev/null
  assert_eq triage "$(_status "$a")"
  assert_eq closed "$("${A[@]}" get "$b" | jq -r .state)"
  assert_contains "$(_labels "$b")" wontfix
}

test_invalid_result_releases_then_needs_human() {
  _setup
  local id; id="$(_new t)"; _set "$id" planned
  FAKE_RESULT='{"label":"approved","summary":"nope"}' _step L4 sample >/dev/null
  assert_eq planned "$(_status "$id")"
  assert_contains "$("${A[@]}" get "$id" | jq -r '.comments[-1].body')" "factory:release"
  FAKE_ARGV="$T/argv" FAKE_RESULT='{"label":"in-review","summary":"no pr"}' _step L4 sample >/dev/null
  assert_contains "$(cat "$T/argv")" "--model"$'\n'"opus"   # no design: medium; the retry escalates one tier
  assert_eq needs-human "$(_status "$id")"
}

test_missing_result_is_a_failed_attempt() {
  _setup
  local id; id="$(_new t)"; _set "$id" triage
  local out; out="$(FAKE_EXIT=1 _step L2 sample)"
  assert_eq failed "$(jq -r .outcome <<<"$out")"
  assert_eq triage "$(_status "$id")"
}

test_l2_gates_size_and_generation() {
  POLICY=$'policy_version: 1\neligible_sizes: [XS]' _setup
  local id; id="$(_new t)"; _set "$id" triage
  FAKE_RESULT='{"label":"ready-for-agent","summary":"ok","repo":"api","size":"S"}' _step L2 sample >/dev/null
  assert_eq ready-for-human "$(_status "$id")"
}

test_l3_hands_a_larger_ticket_to_a_person_before_designing() {
  _setup
  local id out; id="$(_new t)"; "$STEP" L1 sample >/dev/null
  FAKE_RESULT='{"label":"ready-for-agent","summary":"Ready.","repo":"api","size":"S"}' _step L2 sample >/dev/null
  _ticket_json "$id" '.labels = [.labels[] | if . == "size:S" then "size:M" else . end]'   # a person re-sized it
  out="$(FAKE_ARGV="$T/argv" FAKE_RESULT='{"label":"planned","summary":"x","design":{"complexity":"low"}}' _step L3 sample)"
  assert_eq needs-human "$(_status "$id")"
  [[ ! -f "$T/argv" ]] || _fail "an agent ran for a size M ticket"
  assert_contains "$(jq -r .summary <<<"$out")" "size M"
}

test_step_output_carries_the_report_line() {
  _setup
  local id; id="$(_new t)"; "$STEP" L1 sample >/dev/null
  assert_eq "Ready for the agent." "$(FAKE_RESULT='{"label":"ready-for-agent","summary":"Ready for the agent.\nMore detail.","repo":"api","size":"S"}' _step L2 sample | jq -r .summary)"
}

test_l2_clarification_cap() {
  _setup
  local id; id="$(_new t)"; local i
  for i in 1 2 3; do
    _set "$id" triage
    FAKE_RESULT='{"label":"needs-info","summary":"questions","comment":"Which format?"}' _step L2 sample >/dev/null
  done
  assert_eq needs-info "$(_status "$id")"
  _set "$id" triage
  FAKE_RESULT='{"label":"needs-info","summary":"more","comment":"And which columns?"}' _step L2 sample >/dev/null
  assert_eq needs-human "$(_status "$id")"
}

test_created_tickets_carry_origin_and_generation() {
  _setup
  local id; id="$(_new t)"; _set "$id" merged
  _ticket_json "$id" '.comments += [{"id":"90","body":"<!-- factory:report {\"label_after\":\"in-review\",\"links\":{\"pr\":\"local/1\"},\"repo\":\"api\",\"run\":\"r-0\",\"step\":\"L4\"} -->","author":"f","created_at":"2026-01-01T00:00:00Z"}]'
  FAKE_RESULT='{"label":"ready-to-test","summary":"one","create_tickets":[{"title":"Fix dates","body":"x","fingerprint":"repo:api|kind:techdebt|file:d.py"}]}' \
    _step L7 sample >/dev/null
  FAKE_RESULT='{"label":"ready-to-test","summary":"again","create_tickets":[{"title":"Fix dates","body":"x","fingerprint":"repo:api|kind:techdebt|file:d.py"}]}' \
    _step L7 sample >/dev/null  # no claim: ticket left merged
  local new; new="$("${A[@]}" list --status none | jq -r '.[0].id')"
  assert_contains "$("${A[@]}" get "$new" | jq -r .body)" "factory:origin ticket=$id step=L7 generation=1"
  assert_eq "from:L7" "$(_labels "$new")"
  assert_eq ready-to-test "$(_status "$id")"
}

test_mode_off_and_human_policy() {
  POLICY=$'policy_version: 1\nsteps:\n  L2: {mode: off}' _setup
  local id; id="$(_new t)"; _set "$id" triage
  assert_eq nothing-to-do "$(_step L2 sample | jq -r .outcome)"
  _set "$id" approved
  assert_eq awaiting-merge "$("$STEP" L8 sample | jq -r .label)"
}

test_l5_verdict_checked_and_posted() {
  _setup; _fake_gh
  export FACTORY_SIGNING_KEY=k1
  local id; id="$(_l8_ticket)"; _set "$id" in-review
  echo '{"number":1,"url":"https://github.com/o/r/pull/1","state":"OPEN","headRefOid":"abc123","files":[],"statusCheckRollup":[],"reviews":[],"comments":[]}' > "$T/pr.json"
  FAKE_RESULT='{"label":"approved","summary":"ok","links":{"pr":"https://github.com/o/r/pull/1"},"verdict":{"value":"approve","sha":"zzz","merge_risk":"two-way"}}' \
    _step L5 sample >/dev/null
  assert_eq in-review "$(_status "$id")"   # stale SHA: released
  FAKE_ENV="$T/env" FAKE_RESULT='{"label":"approved","summary":"ok","links":{"pr":"https://github.com/o/r/pull/1"},"verdict":{"value":"approve","sha":"abc123","merge_risk":"two-way"}}' \
    _step L5 sample >/dev/null
  assert_eq approved "$(_status "$id")"
  assert_contains "$(cat "$T/pr-comments.txt")" "factory:verdict value=approve sha=abc123 risk=two-way"
  assert_contains "$(cat "$T/pr-comments.txt")" " sig="
  assert_not_contains "$(cat "$T/env")" "FACTORY_SIGNING_KEY"
}

_l8_ticket() {
  local id; id="$(_new t)"
  "${A[@]}" set-status "$id" approved >/dev/null
  # a signed L4 report naming the PR, as the worker writes it
  python3 -I - "$WS/tickets/$id.json" "$FACTORY_ROOT/bin/lib" <<'PY'
import json, sys
sys.path.insert(0, sys.argv[2])
from factory import markers
p = sys.argv[1]; t = json.load(open(p))
t["labels"].append("size:S")
t["comments"].append({"id": "50", "author": "f", "created_at": "2026-01-01T00:00:00Z",
  "body": markers.fmt_json("report", {"step": "L4", "run": "r-0", "label_after": "in-review", "repo": "api",
                                      "links": {"pr": "https://github.com/o/r/pull/1"}})})
json.dump(t, open(p, "w"))
PY
  echo "$id"
}

_pr_json() {  # _pr_json <verdict-comment-body> [checks-state] [files-json]
  jq -n --arg c "$1" --arg s "${2:-SUCCESS}" --argjson f "${3:-[]}" '{number:1,url:"https://github.com/o/r/pull/1",
    state:"OPEN",isDraft:true,headRefOid:"abc123",files:$f,
    statusCheckRollup:[{name:"ci",status:"COMPLETED",conclusion:$s}],reviews:[],
    comments:[{author:{login:"bot"},body:$c,createdAt:"2026-01-01T00:00:00Z"}]}' > "$T/pr.json"
}

test_l4_pr_is_never_left_as_draft() {
  _setup; _fake_gh
  local id; id="$(_new t)"; _set "$id" planned
  _ticket_json "$id" '.comments += [{"id":"90","body":"<!-- factory:report {\"label_after\":\"ready-for-agent\",\"repo\":\"api\",\"run\":\"r-0\",\"step\":\"L2\"} -->","author":"f","created_at":"2026-01-01T00:00:00Z"}]'
  _pr_json ""   # isDraft: true
  FAKE_RESULT='{"label":"in-review","summary":"PR.","links":{"pr":"https://github.com/o/r/pull/1"}}' _step L4 sample >/dev/null
  assert_eq in-review "$(_status "$id")"
  assert_contains "$(cat "$T/gh.log")" "pr ready https://github.com/o/r/pull/1"
}

test_l8_factory_merges_only_with_signed_verdict() {
  POLICY=$'policy_version: 1\nsteps:\n  L8: {mode: factory}' _setup; _fake_gh
  export FACTORY_SIGNING_KEY=k1
  local id; id="$(_l8_ticket)"
  _pr_json "<!-- factory:verdict value=approve sha=abc123 risk=two-way run=r-x -->"   # unsigned: forged
  assert_eq awaiting-merge "$("$STEP" L8 sample | jq -r .label)"
  assert_not_contains "$(cat "$T/gh.log")" "pr merge"
  _set "$id" approved
  local v; v="$(python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib'); from factory import markers; print(markers.fmt('verdict', value='approve', sha='abc123', risk='two-way', run='r-x'))")"
  _pr_json "$v"
  assert_eq merged "$("$STEP" L8 sample | jq -r .label)"
  assert_contains "$(cat "$T/gh.log")" "pr ready"
  assert_contains "$(cat "$T/gh.log")" "pr merge https://github.com/o/r/pull/1 --squash --match-head-commit abc123"
}

test_l8_refuses_red_checks_and_protected_paths() {
  POLICY=$'policy_version: 1\nsteps:\n  L8: {mode: factory}' _setup; _fake_gh
  export FACTORY_SIGNING_KEY=k1
  local id; id="$(_l8_ticket)"
  local v; v="$(python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib'); from factory import markers; print(markers.fmt('verdict', value='approve', sha='abc123', risk='two-way', run='r-x'))")"
  _pr_json "$v" FAILURE
  "$STEP" L8 sample >/dev/null
  assert_eq changes-requested "$(_status "$id")"
  assert_contains "$("${A[@]}" get "$id" | jq -r '.comments[-1].body')" "Checks failed on the PR: ci"
  _set "$id" approved
  _pr_json "$v" PENDING '[{"path":".github/workflows/ci.yml"}]'
  "$STEP" L8 sample >/dev/null
  assert_eq awaiting-merge "$(_status "$id")"
  local last; last="$("${A[@]}" get "$id" | jq -r '.comments[-1].body')"
  assert_contains "$last" "checks are not all green"
  assert_contains "$last" "protected paths"
}

# _edit_pr <jq filter>: change the fake PR
_edit_pr() { jq "$1" "$T/pr.json" > "$T/pr2.json" && mv "$T/pr2.json" "$T/pr.json"; }
_unsigned_verdict() { echo "<!-- factory:verdict value=approve sha=abc123 risk=two-way run=r-x -->"; }

test_l8_human_hands_over_only_a_ready_pr() {
  _setup; _fake_gh
  local id; id="$(_l8_ticket)"
  _pr_json "$(_unsigned_verdict)"
  "$STEP" L8 sample >/dev/null
  assert_eq awaiting-merge "$(_status "$id")"
  assert_contains "$(cat "$T/gh.log")" "pr ready"          # was a draft
  assert_not_contains "$(cat "$T/gh.log")" "pr merge"
  _set "$id" approved; _edit_pr '.state = "MERGED"'
  "$STEP" L8 sample >/dev/null; assert_eq merged "$(_status "$id")"
  _set "$id" approved; _edit_pr '.state = "OPEN" | .mergeable = "CONFLICTING"'
  "$STEP" L8 sample >/dev/null; assert_eq changes-requested "$(_status "$id")"
  _set "$id" approved; _edit_pr '.mergeable = "MERGEABLE" | .headRefOid = "def456"'
  "$STEP" L8 sample >/dev/null; assert_eq in-review "$(_status "$id")"
  _set "$id" approved; _edit_pr '.state = "CLOSED"'
  "$STEP" L8 sample >/dev/null; assert_eq needs-human "$(_status "$id")"
}

test_l4_person_ready_keeps_draft() {
  _setup; _fake_gh
  yq -i '.repos[0].pr = {"ready": "person"}' "$WS/.factory/repos.yaml"
  local id; id="$(_new t)"; _set "$id" planned
  _ticket_json "$id" '.comments += [{"id":"90","body":"<!-- factory:report {\"label_after\":\"ready-for-agent\",\"repo\":\"api\",\"run\":\"r-0\",\"step\":\"L2\"} -->","author":"f","created_at":"2026-01-01T00:00:00Z"}]'
  _pr_json ""   # isDraft: true
  FAKE_RESULT='{"label":"in-review","summary":"PR.","links":{"pr":"https://github.com/o/r/pull/1"}}' _step L4 sample >/dev/null
  assert_eq in-review "$(_status "$id")"
  assert_not_contains "$(cat "$T/gh.log")" "pr ready"
}

test_human_l8_person_ready_hands_over_draft() {
  _setup; _fake_gh
  yq -i '.repos[0].pr = {"ready": "person"}' "$WS/.factory/repos.yaml"
  local id; id="$(_l8_ticket)"
  _pr_json "$(_unsigned_verdict)"   # isDraft: true
  "$STEP" L8 sample >/dev/null
  assert_eq awaiting-merge "$(_status "$id")"
  assert_not_contains "$(cat "$T/gh.log")" "pr ready"
}

test_supervisor_sends_back_stale_waiting_prs() {
  _setup; _fake_gh
  local id; id="$(_l8_ticket)"; _set "$id" awaiting-merge
  _pr_json "$(_unsigned_verdict)" PENDING
  "$SUP" sample >/dev/null; assert_eq awaiting-merge "$(_status "$id")"   # still running: leave it
  _edit_pr '.mergeable = "CONFLICTING" | .baseRefName = "develop"'
  "$SUP" sample >/dev/null; assert_eq changes-requested "$(_status "$id")"
  assert_contains "$("${A[@]}" get "$id" | jq -r '.comments[-1].body')" 'conflicts with `develop`'
  _set "$id" awaiting-merge; _edit_pr '.mergeable = "MERGEABLE" | .headRefOid = "def456"'
  "$SUP" sample >/dev/null; assert_eq in-review "$(_status "$id")"
}

# _origin: give the sample repo a bare origin; sets BASE_SHA (origin main, ahead of the checkout,
# which sits on another branch) and PR_SHA (refs/pull/1/head)
_origin() {
  local r="$WS/repos/api"
  make_bare_from "$r" "$T/api.git"
  git clone -q "$T/api.git" "$T/other"
  echo new > "$T/other/new.txt"; commit_all "$T/other" new; git -C "$T/other" push -q origin main
  BASE_SHA="$(git -C "$T/other" rev-parse HEAD)"
  git -C "$T/other" switch -q -c feat; echo pr > "$T/other/pr.txt"; commit_all "$T/other" pr
  git -C "$T/other" push -q origin HEAD:refs/pull/1/head
  PR_SHA="$(git -C "$T/other" rev-parse HEAD)"
  git -C "$r" switch -q -c leftover
}

test_subtask_works_on_its_parents_branch_created_from_branch() {
  _setup; _origin
  yq -i '.repos[0].subtask_branch = "parent"' "$WS/.factory/repos.yaml"
  local parent id c; parent="$(_new epic)"; id="$(_new part)"
  _ticket_json "$id" ".parent = \"$parent\""; _set "$id" planned
  c="$("$STEP" claim L4 sample)"
  assert_eq "$parent" "$(jq -r .base <<<"$c")"
  assert_eq "$BASE_SHA" "$(git -C "$T/api.git" rev-parse "refs/heads/$parent")"
  assert_eq "$BASE_SHA" "$(git -C "$(jq -r .folder <<<"$c")" rev-parse HEAD)"
}

test_subtask_reuses_an_existing_parent_branch() {
  _setup; _origin
  yq -i '.repos[0].subtask_branch = "parent"' "$WS/.factory/repos.yaml"
  local parent id c; parent="$(_new epic)"; id="$(_new part)"
  git -C "$T/other" push -q origin "$PR_SHA:refs/heads/$parent"
  _ticket_json "$id" ".parent = \"$parent\""; _set "$id" planned
  c="$("$STEP" claim L4 sample)"
  assert_eq "$PR_SHA" "$(git -C "$(jq -r .folder <<<"$c")" rev-parse HEAD)"
}

test_subtask_branch_unset_or_no_parent_works_on_branch() {
  _setup; _origin
  local parent id c; parent="$(_new epic)"; id="$(_new part)"
  _ticket_json "$id" ".parent = \"$parent\""; _set "$id" planned
  c="$("$STEP" claim L4 sample)"
  assert_eq main "$(jq -r .base <<<"$c")"
  "$STEP" release sample --ticket "$id" --run "$(jq -r .run <<<"$c")" >/dev/null
  yq -i '.repos[0].subtask_branch = "parent"' "$WS/.factory/repos.yaml"
  local lone; lone="$(_new lone)"; _set "$lone" planned
  c="$("$STEP" claim L4 sample --ticket "$lone")"
  assert_eq main "$(jq -r .base <<<"$c")"
  assert_eq "" "$(git -C "$T/api.git" branch --list "$parent")"
}

test_review_sends_a_subtask_pr_against_branch_to_a_person() {
  _setup; _fake_gh
  yq -i '.repos[0].subtask_branch = "parent"' "$WS/.factory/repos.yaml"
  local parent id; parent="$(_new epic)"; id="$(_l8_ticket)"
  _ticket_json "$id" ".parent = \"$parent\""; _set "$id" in-review
  _pr_json ""; _edit_pr '.baseRefName = "main"'
  local out; out="$("$STEP" L5 sample --agent claude)"
  assert_eq needs-human "$(jq -r .label <<<"$out")"
  assert_contains "$("${A[@]}" get "$id" | jq -r '.comments[-1].body')" "target \`$parent\`"
}

test_l9_tests_the_base_branch_in_a_clean_worktree() {
  _setup; _origin
  yq -i '.repos[0].commands.e2e = "test -f new.txt && echo dirt > README.md"' "$WS/.factory/repos.yaml"
  local id; id="$(_new t)"; _set "$id" ready-to-test
  assert_eq ready-to-deploy "$("$STEP" L9 sample | jq -r .label)"
  assert_contains "$("${A[@]}" get "$id" | jq -r '.comments[-1].body')" "main@${BASE_SHA:0:7}"
  assert_eq "" "$(git -C "$WS/repos/api" status --porcelain)"
  assert_eq leftover "$(git -C "$WS/repos/api" branch --show-current)"
  assert_eq 1 "$(git -C "$WS/repos/api" worktree list | wc -l | tr -d ' ')"
}

test_l9_fails_when_origin_is_unreachable_or_lacks_the_merge() {
  _setup; _fake_gh; _origin
  local id; id="$(_l8_ticket)"; _set "$id" ready-to-test
  _pr_json ""; _edit_pr ".mergeCommit = {oid: \"$PR_SHA\"}"     # merged elsewhere, not into main
  git -C "$WS/repos/api" fetch -q origin refs/pull/1/head
  assert_contains "$("$STEP" L9 sample | jq -r .reason)" "does not contain ${PR_SHA:0:7}"
  assert_eq ready-to-test "$(_status "$id")"
  _pr_json ""; rm -rf "$T/api.git"
  "$STEP" L9 sample >/dev/null
  assert_not_contains "$("${A[@]}" get "$id" | jq -r '[.comments[].body] | join(" ")')" "ready-to-deploy"
}

test_review_runs_get_the_pr_head_and_its_threads() {
  _setup; _fake_gh; _origin
  local id; id="$(_l8_ticket)"; _set "$id" in-review
  _pr_json ""; _edit_pr '.headRefName = "factory/1-x"'
  echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[
    {"isResolved":false,"path":"a.py","line":7,"comments":{"nodes":[{"author":{"login":"alice"},"body":"Why this?"}]}}]}}}}}' > "$T/threads.json"
  local c; c="$("$STEP" claim L5 sample)"
  assert_eq "$PR_SHA" "$(git -C "$(jq -r .folder <<<"$c")" rev-parse HEAD)"
  assert_eq "a.py:7 Why this?" "$(jq -r '.threads[0] | "\(.path):\(.line) \(.comments[0].body)"' "$(jq -r .result_dir <<<"$c")/pr-review.json")"
  local ctx; ctx="$("$FACTORY_ROOT/bin/factory-run" --context-only --step L5 --ticket "$id" --run "$(jq -r .run <<<"$c")" sample/api)"
  assert_contains "$ctx" "pr-review.json"
  assert_contains "$ctx" "$(jq -r .folder <<<"$c")"
  assert_contains "$ctx" 'the head of the PR branch `factory/1-x`'
  assert_not_contains "$ctx" "git push origin HEAD"            # read-only step
  "$STEP" release sample --run "$(jq -r .run <<<"$c")" >/dev/null
  [[ ! -e "$(jq -r .folder <<<"$c")" ]] || _fail "worktree left behind"
  _set "$id" changes-requested
  c="$("$STEP" claim L6 sample)"
  ctx="$("$FACTORY_ROOT/bin/factory-run" --context-only --step L6 --ticket "$id" --run "$(jq -r .run <<<"$c")" sample/api)"
  assert_contains "$ctx" "git push origin HEAD:refs/heads/factory/1-x"
  "$STEP" release sample --run "$(jq -r .run <<<"$c")" >/dev/null
  _set "$id" merged
  c="$("$STEP" claim L7 sample)"
  assert_eq "$BASE_SHA" "$(git -C "$(jq -r .folder <<<"$c")" rev-parse HEAD)"
  assert_file "$(jq -r .result_dir <<<"$c")/pr-review.json"
}

test_unreadable_threads_release_the_run() {
  _setup; _fake_gh; _origin
  local id; id="$(_l8_ticket)"; _set "$id" changes-requested
  _pr_json ""; echo 'not json' > "$T/threads.json"
  assert_eq failed "$("$STEP" claim L6 sample | jq -r .outcome)"
  assert_eq changes-requested "$(_status "$id")"
}

test_guards_apply_in_run_worktrees() {
  _setup; _origin
  yq -i '.repos[0].protected = ["infra/**"]' "$WS/.factory/repos.yaml"
  local id; id="$(_new t)"; _set "$id" planned
  local f; f="$("$STEP" claim L4 sample | jq -r .folder)"
  local G="$FACTORY_ROOT/guards"; mkdir -p "$f/infra"
  assert_exit 2 "$G/check-protected-path" "$f/infra/main.tf"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$f/.github/workflows/ci.yml"
  FACTORY_RUN=1 assert_exit 0 "$G/check-protected-path" "$f/src/a.ts"
  # the same inside a hook, where git exports GIT_DIR
  ( cd "$f" && GIT_DIR="$(git rev-parse --git-dir)" assert_exit 2 "$G/check-protected-path" "$f/infra/main.tf" )
  yq -i '.repos[0].release_branch = "rel"' "$WS/.factory/repos.yaml"
  ( cd "$f" && assert_exit 2 "$G/check-git-command" "git push origin HEAD:refs/heads/rel" )
  ( cd "$f" && assert_exit 0 "$G/check-git-command" "git push origin HEAD:refs/heads/factory/1-x" )
}

test_l9_pass_and_fail() {
  _setup
  local id; id="$(_new t)"; _set "$id" ready-to-test
  _ticket_json "$id" '.comments += [{"id":"90","body":"<!-- factory:report {\"repo\":\"api\",\"run\":\"r\",\"step\":\"L2\"} -->","author":"f","created_at":"2026-01-01T00:00:00Z"}]'
  assert_eq ready-to-deploy "$("$STEP" L9 sample | jq -r .label)"
  yq -i '.repos[0].commands.e2e = "echo boom; exit 1"' "$WS/.factory/repos.yaml"
  _set "$id" ready-to-test
  assert_eq test-failed "$("$STEP" L9 sample | jq -r .label)"
  assert_eq 1 "$("${A[@]}" list --status none | jq length)"
}

test_l10_human_policy_then_verify() {
  _setup
  yq -i '.deploy = {"command": "true", "verify": "true"}' "$WS/.factory/repos.yaml"
  local a b; a="$(_new a)"; b="$(_new b)"; _set "$a" ready-to-deploy; _set "$b" ready-to-deploy
  assert_eq '["1","2"]' "$("$STEP" L10 sample | jq -c .to_human)"
  assert_eq awaiting-deploy "$(_status "$a")"
  _set "$a" deployed                       # a person deployed it
  assert_eq '["1"]' "$("$STEP" L10 sample | jq -c .verified)"
  assert_eq closed "$("${A[@]}" get "$a" | jq -r .state)"
}

test_l10_factory_batch_and_rollback() {
  POLICY=$'policy_version: 1\nsteps:\n  L10: {mode: factory}' _setup
  yq -i ".deploy = {\"command\": \"echo d >> $T/deploys\", \"verify\": \"false\", \"rollback\": \"echo r >> $T/rollbacks\"}" "$WS/.factory/repos.yaml"
  local a b; a="$(_new a)"; b="$(_new b)"; _set "$a" ready-to-deploy; _set "$b" ready-to-deploy
  local out; out="$("$STEP" L10 sample)"
  assert_eq 1 "$(wc -l < "$T/deploys" | tr -d ' ')"    # one deploy for the batch
  assert_eq '["1","2"]' "$(jq -c .deployed <<<"$out")"
  assert_eq '["1","2"]' "$(jq -c .failed <<<"$out")"   # verification failed
  assert_eq 1 "$(wc -l < "$T/rollbacks" | tr -d ' ')"
  assert_eq deploy-failed "$(_status "$a")"
  assert_eq 1 "$("${A[@]}" list --status none | jq length)"   # one incident ticket
}

test_conductor_claim_and_complete() {
  _setup
  local id; id="$(_new t)"; _set "$id" triage
  local c; c="$("$STEP" claim L2 sample)"
  assert_eq triaging "$(_status "$id")"
  assert_contains "$(jq -r .prompt <<<"$c")" "--context-only --step L2"
  printf '{"label":"wontfix","summary":"Out of scope."}' > "$(jq -r .result_dir <<<"$c")/result.json"
  "$STEP" complete sample --run "$(jq -r .run <<<"$c")" >/dev/null
  assert_eq closed "$("${A[@]}" get "$id" | jq -r .state)"
}

test_worker_posts_one_comment_per_run() {
  _setup
  local id; id="$(_new t)"; _set "$id" triage
  local c; c="$("$STEP" claim L2 sample)"
  local rd; rd="$(jq -r .result_dir <<<"$c")"
  printf '> *This was generated by AI during triage.*\n\n## Questions\n\nWhich scanner?\n' > "$rd/notes.md"
  printf '{"label":"needs-info","summary":"Asked the owner.","comment_file":"notes.md"}' > "$rd/result.json"
  "$STEP" complete sample --run "$(jq -r .run <<<"$c")" >/dev/null
  assert_eq needs-info "$(_status "$id")"
  # the claim is gone; the report carries the agent's text
  assert_eq 1 "$("${A[@]}" get "$id" | jq '.comments | length')"
  local b; b="$("${A[@]}" get "$id" | jq -r '.comments[0].body')"
  assert_contains "$(head -1 <<<"$b")" "**L2 Triage / grill** · needs a person"
  assert_contains "$b" '**Status:** `triage` → `needs-info` · **Next:** the reporter'
  assert_contains "$b" "#### Summary"$'\n'"Asked the owner."
  assert_contains "$b" "#### Action needed"
  assert_contains "$b" "#### Details"$'\n'"> *Written by an AI agent in a factory run.*"
  assert_contains "$b" "##### Questions"$'\n\n'"Which scanner?"
  assert_contains "$(tail -1 <<<"$b")" "factory:report"
}

test_release_deletes_the_claim() {
  _setup
  local id; id="$(_new t)"; _set "$id" triage
  local c; c="$("$STEP" claim L2 sample)"
  printf '{"label":"bogus","summary":"x"}' > "$(jq -r .result_dir <<<"$c")/result.json"
  "$STEP" complete sample --run "$(jq -r .run <<<"$c")" >/dev/null || true
  assert_eq triage "$(_status "$id")"
  assert_eq 1 "$("${A[@]}" get "$id" | jq '.comments | length')"
  local b; b="$("${A[@]}" get "$id" | jq -r '.comments[0].body')"
  assert_contains "$b" "**L2 Triage / grill** · attempt 1 of"
  assert_contains "$b" "#### Reason"
  assert_contains "$b" "factory:release"
}

test_result_comment_file_must_stay_in_the_result_folder() {
  _setup
  local id; id="$(_new t)"; _set "$id" triage
  local c; c="$("$STEP" claim L2 sample)"
  printf 'x\n' > "$T/outside.md"
  printf '{"label":"needs-info","summary":"s","comment_file":"../../../outside.md"}' > "$(jq -r .result_dir <<<"$c")/result.json"
  local out; out="$("$STEP" complete sample --run "$(jq -r .run <<<"$c")")"
  assert_eq failed "$(jq -r .outcome <<<"$out")"
}

test_l2_needs_info_without_a_comment_fails() {
  _setup
  local id; id="$(_new t)"; _set "$id" triage
  local out; out="$(FAKE_RESULT='{"label":"needs-info","summary":"questions"}' _step L2 sample)"
  assert_eq failed "$(jq -r .outcome <<<"$out")"
  assert_eq triage "$(_status "$id")"
}

test_conductor_report_times_the_run_from_the_claim() {
  _setup
  local id; id="$(_new t)"; _set "$id" triage
  local c; c="$("$STEP" claim L2 sample)"
  local cj; cj="$(dirname "$(jq -r .result_dir <<<"$c")")/claim.json"
  jq '.started -= 300' "$cj" > "$cj.tmp" && mv "$cj.tmp" "$cj"
  printf '{"label":"wontfix","summary":"Out of scope."}' > "$(jq -r .result_dir <<<"$c")/result.json"
  "$STEP" complete sample --run "$(jq -r .run <<<"$c")" >/dev/null
  local d; d="$("${A[@]}" get "$id" | jq -r '[.comments[].body | select(test("factory:report"))][-1]' \
    | sed -n 's/.*factory:report \(.*\) -->.*/\1/p' | jq .duration_s)"
  [[ "$d" -ge 300 ]] || { echo "duration_s $d, want >= 300"; return 1; }
}

test_dashboard_notified() {
  _setup
  local port=$(( 20000 + RANDOM % 20000 ))
  FACTORY_DASHBOARD_QUIET=1 "$FACTORY_ROOT/bin/factory-dashboard" --port "$port" --sync 3600 >/dev/null 2>&1 &
  local pid=$!; local i
  for i in $(seq 1 50); do curl -sf "http://127.0.0.1:$port/api/v1/health" >/dev/null && break; sleep 0.1; done
  local id; id="$(_new "Dash me")"
  FACTORY_DASHBOARD_URL="http://127.0.0.1:$port" "$STEP" L1 sample >/dev/null
  local t; t="$(curl -sf "http://127.0.0.1:$port/api/v1/tickets/sample/$id")"
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null || true
  assert_eq triage "$(jq -r .status <<<"$t")"
  assert_eq L1 "$(jq -r '.reports[-1].step' <<<"$t")"
}

# ---------------------------------------------------------------- supervisor

test_supervisor_releases_stale_claim() {
  _setup
  local id; id="$(_new t)"; _set "$id" implementing
  _ticket_json "$id" '.comments += [{"id":"9","body":"<!-- factory:claim step=L4 run=r-old at=2026-01-01T00:00:00Z -->","author":"f","created_at":"2026-01-01T00:00:00Z"}]'
  "$SUP" sample >/dev/null
  assert_eq planned "$(_status "$id")"
  assert_contains "$("${A[@]}" get "$id" | jq -r '.comments[-1].body')" "stale claim"
}

test_supervisor_repairs_transition() {
  _setup
  local id; id="$(_new t)"
  _ticket_json "$id" '.labels = ["planned","implementing"] | .comments += [{"id":"9","body":"<!-- factory:claim step=L4 run=r-1 at=2099-01-01T00:00:00Z -->","author":"f","created_at":"2026-01-01T00:00:00Z"}] | .updated_at = "2026-01-01T00:00:00Z"'
  "$SUP" sample >/dev/null
  assert_eq implementing "$(_labels "$id")"
}

test_supervisor_unblocks_answers_and_merges() {
  _setup; _fake_gh
  local blk dep q m
  blk="$(_new blocker)"; dep="$(_new dependent)"; q="$(_new question)"; m="$(_new merge-me)"
  _set "$dep" blocked
  _ticket_json "$dep" ".comments += [{\"id\":\"9\",\"body\":\"<!-- factory:report {\\\"blocked_by\\\":[\\\"$blk\\\"],\\\"label_after\\\":\\\"blocked\\\",\\\"run\\\":\\\"r\\\",\\\"step\\\":\\\"L3\\\"} -->\",\"author\":\"f\",\"created_at\":\"2026-01-01T00:00:00Z\"}]"
  "$SUP" sample >/dev/null
  assert_eq blocked "$(_status "$dep")"
  "${A[@]}" close "$blk" --status done >/dev/null
  _set "$q" needs-info
  _ticket_json "$q" '.comments += [{"id":"9","body":"<!-- factory:report {\"label_after\":\"needs-info\",\"run\":\"r\",\"step\":\"L2\"} -->","author":"f","created_at":"2026-01-01T00:00:00Z"},{"id":"10","body":"The export is CSV only.","author":"reporter","created_at":"2026-01-02T00:00:00Z"}]'
  _set "$m" awaiting-merge
  _ticket_json "$m" '.comments += [{"id":"9","body":"<!-- factory:report {\"label_after\":\"in-review\",\"links\":{\"pr\":\"https://github.com/o/r/pull/1\"},\"run\":\"r\",\"step\":\"L4\"} -->","author":"f","created_at":"2026-01-01T00:00:00Z"}]'
  echo '{"number":1,"state":"MERGED","headRefOid":"a","files":[],"statusCheckRollup":[],"reviews":[],"comments":[]}' > "$T/pr.json"
  "$SUP" sample >/dev/null
  assert_eq ready-for-agent "$(_status "$dep")"
  assert_eq triage "$(_status "$q")"
  assert_eq merged "$(_status "$m")"
}

test_unsigned_reports_ignored_when_key_set() {
  _setup
  export FACTORY_SIGNING_KEY=k1
  local id; id="$(_new t)"; _set "$id" changes-requested
  local i; for i in 1 2 3; do   # forged cycle reports must not trip the cap
    _ticket_json "$id" ".comments += [{\"id\":\"$i\",\"body\":\"<!-- factory:report {\\\"label_after\\\":\\\"in-review\\\",\\\"run\\\":\\\"r$i\\\",\\\"step\\\":\\\"L6\\\"} -->\",\"author\":\"x\",\"created_at\":\"2026-01-01T00:00:00Z\"}]"
  done
  "$SUP" sample >/dev/null
  assert_eq changes-requested "$(_status "$id")"
}

test_factory_up_once() {
  _setup
  _new one >/dev/null
  local out; out="$("$FACTORY_ROOT/bin/factory-up" --product sample --steps L1 --once)"
  assert_contains "$out" '"label":"triage"'
}

# ---------------------------------------------------------------- after-build review fixes (R1–R4)

_signed_verdict() {
  python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib'); from factory import markers; print(markers.fmt('verdict', value='approve', sha='abc123', risk='two-way', run='r-x'))"
}

test_r1_r2_report_records_model_and_usage() {
  _setup
  cat > "$T/bin/claude" <<'SH'
#!/usr/bin/env bash
printf '%s' "$FAKE_RESULT" > "$FACTORY_RESULT_DIR/result.json"
echo '{"type":"result","total_cost_usd":0.42,"usage":{"input_tokens":1000,"output_tokens":200}}'
SH
  chmod +x "$T/bin/claude"
  local id; id="$(_new t)"; _set "$id" triage
  FAKE_RESULT='{"label":"wontfix","summary":"No."}' _step L2 sample >/dev/null
  local r; r="$("${A[@]}" get "$id" | jq -r '[.comments[].body | select(test("factory:report"))][-1]' \
    | sed -n 's/.*factory:report \({.*}\) -->.*/\1/p')"
  assert_eq tier:medium "$(jq -r .model <<<"$r")"
  assert_eq sonnet "$(jq -r .model_name <<<"$r")"
  assert_eq 0.42 "$(jq -r .usage.cost_usd <<<"$r")"
  assert_eq 1000 "$(jq -r .usage.input_tokens <<<"$r")"
}

test_r2_r3_failed_runs_counted_after_rebuild() {
  _setup
  cat > "$T/bin/claude" <<'SH'
#!/usr/bin/env bash
echo '{"type":"result","total_cost_usd":0.10,"usage":{"input_tokens":1,"output_tokens":1}}'
exit 1
SH
  chmod +x "$T/bin/claude"
  local id; id="$(_new t)"; _set "$id" triage
  _step L2 sample >/dev/null
  assert_contains "$("${A[@]}" get "$id" | jq -r '.comments[-1].body')" "cost_usd=0.1"
  local out; out="$("$FACTORY_ROOT/bin/factory-dashboard" --once)"
  assert_eq 1 "$(jq '.metrics.runs_by_step.L2.failed' <<<"$out")"
  assert_eq 0.1 "$(jq '.metrics.cost_usd_by_step.L2' <<<"$out")"
}

test_r4_unresolved_thread_blocks_merge() {
  POLICY=$'policy_version: 1\nsteps:\n  L8: {mode: factory}' _setup; _fake_gh
  export FACTORY_SIGNING_KEY=k1
  local id; id="$(_l8_ticket)"
  _pr_json "$(_signed_verdict)"
  echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[
    {"isResolved":false,"comments":{"nodes":[{"author":{"login":"alice"},"body":"Why this?"}]}},
    {"isResolved":false,"comments":{"nodes":[{"author":{"login":"bot"},"body":"nit"}]}},
    {"isResolved":true,"comments":{"nodes":[{"author":{"login":"carol"},"body":"ok"}]}}]}}}}}' > "$T/threads.json"
  "$STEP" L8 sample >/dev/null
  assert_eq awaiting-merge "$(_status "$id")"
  local last; last="$("${A[@]}" get "$id" | jq -r '.comments[-1].body')"
  assert_contains "$last" "1 unresolved review thread(s) from alice"
  assert_not_contains "$(cat "$T/gh.log")" "pr merge"
}

test_r4_human_comment_after_verdict_blocks_merge() {
  POLICY=$'policy_version: 1\nsteps:\n  L8: {mode: factory}' _setup; _fake_gh
  export FACTORY_SIGNING_KEY=k1
  local id; id="$(_l8_ticket)"
  _pr_json "$(_signed_verdict)"
  jq '.comments += [{author:{login:"dave"},body:"Wait, does this handle empty files?",createdAt:"2026-01-02T00:00:00Z"}]' \
    "$T/pr.json" > "$T/pr2.json" && mv "$T/pr2.json" "$T/pr.json"
  "$STEP" L8 sample >/dev/null
  assert_contains "$("${A[@]}" get "$id" | jq -r '.comments[-1].body')" "dave commented after the verdict"
}

test_r4_unreadable_threads_fail_closed() {
  POLICY=$'policy_version: 1\nsteps:\n  L8: {mode: factory}' _setup; _fake_gh
  export FACTORY_SIGNING_KEY=k1
  local id; id="$(_l8_ticket)"
  _pr_json "$(_signed_verdict)"
  echo 'not json' > "$T/threads.json"
  "$STEP" L8 sample >/dev/null
  assert_eq awaiting-merge "$(_status "$id")"
  assert_contains "$("${A[@]}" get "$id" | jq -r '.comments[-1].body')" "review threads could not be read"
}

# what the agent sees in its result folder: the ticket and, for L2, the open tickets
test_ticket_snapshot_written() {
  _setup
  cat > "$T/bin/claude" <<SH
#!/usr/bin/env bash
mkdir -p "$T/snap"; cp "\$FACTORY_RESULT_DIR"/*.json "$T/snap/" 2>/dev/null
[[ -n "\${FAKE_RESULT:-}" ]] && printf '%s' "\$FAKE_RESULT" > "\$FACTORY_RESULT_DIR/result.json"
exit 0
SH
  local id other; id="$(_new "CSV export" "Please add CSV export")"; other="$(_new "Dark mode")"
  printf 'a note for the agent
' > "$T/c.md"; "${A[@]}" comment "$id" --body-file "$T/c.md" >/dev/null
  "$STEP" L1 sample >/dev/null
  FAKE_RESULT='{"label":"ready-for-agent","summary":"Ready.","repo":"api","size":"S"}' _step L2 sample >/dev/null
  assert_eq "$id" "$(jq -r .id "$T/snap/ticket.json")"
  assert_contains "$(jq -r '[.comments[].body] | join("|")' "$T/snap/ticket.json")" "a note for the agent"
  [[ -f "$T/snap/open-tickets.json" ]] || _fail "no open-tickets.json for L2"
  assert_contains "$(jq -r '.[].id' "$T/snap/open-tickets.json")" "$id"
  assert_eq "id,labels,title" "$(jq -r '.[0] | keys | join(",")' "$T/snap/open-tickets.json")"
  rm -rf "$T/snap"
  FAKE_RESULT='{"label":"planned","summary":"Design.","design":{"complexity":"high","open_points":1}}' _step L3 sample >/dev/null
  assert_eq "$id" "$(jq -r .id "$T/snap/ticket.json")"
  [[ ! -f "$T/snap/open-tickets.json" ]] || _fail "open-tickets.json written for L3"
}

# ---------------------------------------------------------------- end to end on tracker/host pairings
# One ticket walks L1 → L2 → L3 → L4 → L5 (approve) → human L8 → a person merges → supervisor → L7 → L9 →
# L10 (factory deploy) → done, with fake agents, on pairings other than local tracker + GitHub.
source "${FACTORY_ROOT:-$(dirname "${BASH_SOURCE[0]}")/..}/tests/helpers/fake_glab.sh"
source "${FACTORY_ROOT:-$(dirname "${BASH_SOURCE[0]}")/..}/tests/helpers/fake_gh_issues.sh"

_e2e() {  # _e2e <repo url>: product `sample` in $WS, repo api checked out without an origin, factory deploys
  T="$(mktmp)"
  export FACTORY_PRODUCTS_DIR="$T/products" FACTORY_RUNS_DIR="$T/runs" FACTORY_WORK_DIR="$T/work"
  unset FACTORY_SIGNING_KEY FACTORY_DASHBOARD_URL
  WS="$T/products/sample"
  make_v2_workspace "$WS" "[{\"name\":\"api\",\"url\":\"$1\",\"branch\":\"main\",\"commands\":{\"test\":\"true\",\"e2e\":\"true\"}}]" \
    $'policy_version: 1\nsteps:\n  L10: {mode: factory}'
  yq -i '.deploy = {"command": "true", "verify": "true"}' "$WS/.factory/repos.yaml"
  make_repo "$WS/repos/api"
  HEAD_SHA="$(git -C "$WS/repos/api" rev-parse HEAD)"
  fake_agent "$T/bin"
  export PATH="$T/bin:$PATH"
}

_e2e_jira() {  # Jira tracker (project EX, issue EX-1) on a fake Jira; transitions to In Progress (21) and Validation (31)
  JD="$T/jira"; mkdir -p "$JD"
  export FACTORY_JIRA_EMAIL=bot@example.com FACTORY_JIRA_API_TOKEN=tok
  local port; port="$(python3 -I -c "import socket; s=socket.socket(); s.bind(('127.0.0.1',0)); print(s.getsockname()[1])")"
  P="$port" yq -i '.tracker = {"type": "jira", "site": "http://127.0.0.1:" + strenv(P), "project": "EX"}' "$WS/.factory/repos.yaml"
  echo '[{"key": "EX-1", "summary": "CSV export", "description": "Add CSV export.", "labels": [], "status": "To Do",
          "category": "new", "created": "2020-01-01T00:00:00.000+0000", "comments": []}]' > "$JD/issues.json"
  echo '[{"id": "21", "name": "Start", "to": "In Progress"}, {"id": "31", "name": "Validate", "to": "Validation"}]' \
    > "$JD/transitions.json"
  python3 -I "$FACTORY_ROOT/tests/helpers/fake_jira.py" "$port" "$JD" >/dev/null 2>&1 &
  JPID=$!
  trap 'rc=$?; kill '"$JPID"' 2>/dev/null; cleanup_tmp; exit $rc' EXIT
  local i; for i in $(seq 1 50); do [[ -f "$JD/started" ]] && break; sleep 0.1; done
  A=("$FACTORY_ROOT/trackers/jira/adapter" --workspace "$WS")
}

_e2e_gh_host() {  # fake gh for the GitHub host: `pr view` → $T/pr.json, `pr list` → $T/pr-list.json, no threads
  cat > "$T/bin/gh" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$T/gh.log"
case "\$1 \$2" in
  "pr view") cat "$T/pr.json" ;;
  "pr list") cat "$T/pr-list.json" ;;
  "pr comment") cat >> "$T/pr-comments.txt" ;;
  "api graphql") echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[]}}}}}' ;;
esac
exit 0
SH
  chmod +x "$T/bin/gh"
}

_e2e_mr() {  # _e2e_mr <jq filter>: write or change the fake glab's MR !1 of g/api
  [[ -f "$T/glab/mr_view.json" ]] || jq -n --arg s "$HEAD_SHA" '{iid: 1, web_url: "https://gitlab.com/g/api/-/merge_requests/1",
    state: "opened", draft: true, sha: $s, target_branch: "main", source_branch: "ai/EX-1-csv",
    has_conflicts: false, detailed_merge_status: "mergeable"}' > "$T/glab/mr_view.json"
  jq "$1" "$T/glab/mr_view.json" > "$T/glab/mr.tmp" && mv "$T/glab/mr.tmp" "$T/glab/mr_view.json"
}

_e2e_merge() {  # a person merges the change into main; prints the merge commit
  echo csv > "$WS/repos/api/csv.txt"; commit_all "$WS/repos/api" "Merge CSV export" >/dev/null
  git -C "$WS/repos/api" rev-parse HEAD
}

_e2e_front() {  # _e2e_front <pr url>: L1 → L2 → L3 → L4 → L5 approves $HEAD_SHA → human L8 hands over
  assert_eq triage "$("$STEP" L1 sample | jq -r .label)"
  assert_eq ready-for-agent "$(FAKE_RESULT='{"label":"ready-for-agent","summary":"Ready.","repo":"api","size":"S"}' \
    _step L2 sample | jq -r .label)"
  assert_eq planned "$(FAKE_RESULT='{"label":"planned","summary":"Design.","design":{"complexity":"low"}}' \
    _step L3 sample | jq -r .label)"
  # Results are built outside $(...): bash 3.2 brace-expands {a,b} in "..." nested in $(...).
  local l4="{\"label\":\"in-review\",\"summary\":\"PR.\",\"links\":{\"pr\":\"$1\"}}"
  local l5="{\"label\":\"approved\",\"summary\":\"ok\",\"verdict\":{\"value\":\"approve\",\"sha\":\"$HEAD_SHA\",\"merge_risk\":\"two-way\"}}"
  assert_eq in-review "$(FAKE_RESULT="$l4" _step L4 sample | jq -r .label)"
  assert_eq approved "$(FAKE_RESULT="$l5" _step L5 sample | jq -r .label)"
  assert_eq awaiting-merge "$("$STEP" L8 sample | jq -r .label)"
}

_e2e_back() {  # _e2e_back <id>: the supervisor sees the merge; L7 → L9 → L10 deploys and verifies
  "$SUP" sample >/dev/null
  assert_eq merged "$("${A[@]}" get "$1" | jq -r .status)"
  assert_eq ready-to-test "$(FAKE_RESULT='{"label":"ready-to-test","summary":"Nothing to harvest."}' \
    _step L7 sample | jq -r .label)"
  assert_eq ready-to-deploy "$("$STEP" L9 sample | jq -r .label)"
  assert_eq "[\"$1\"]" "$("$STEP" L10 sample | jq -c .verified)"
  assert_eq done "$("${A[@]}" get "$1" | jq -r .status)"
}

test_e2e_jira_gitlab() {
  _e2e https://gitlab.com/g/api.git; _e2e_jira; fake_glab "$T/bin"
  yq -i '.tracker.close = {} | .repos[0].pr = {"ready": "person"}' "$WS/.factory/repos.yaml"
  sed_i 's/^| `designing` | `designing` | *|/| `designing` | `designing` | In Progress |/' "$WS/.factory/labels.md"
  sed_i 's/^| `in-review` | `in-review` | *|/| `in-review` | `in-review` | Validation |/' "$WS/.factory/labels.md"
  _e2e_mr '.'
  _e2e_front https://gitlab.com/g/api/-/merge_requests/1
  assert_contains "$(cat "$T/glab.log")" "projects/g%2Fapi/merge_requests/1/notes"   # the verdict
  local m; m="$(_e2e_merge)"
  _e2e_mr ".state = \"merged\" | .merge_commit_sha = \"$m\""
  _e2e_back EX-1
  assert_eq "21 31" "$(grep 'POST /rest/api/2/issue/EX-1/transitions' "$JD/requests.log" \
    | grep -o '"id": "[0-9]*"' | grep -o '[0-9][0-9]*' | paste -sd' ' -)"
  assert_not_contains "$(cat "$T/glab.log")" "--ready"     # a person un-drafts
  assert_not_contains "$(cat "$T/glab.log")" "mr merge"
  assert_eq "done open" "$("${A[@]}" get EX-1 | jq -r '.status + " " + .state')"
  assert_eq "Validation indeterminate" "$(jq -r '.[0].status + " " + .[0].category' "$JD/issues.json")"
}

test_e2e_jira_github() {
  _e2e https://github.com/o/api.git; _e2e_jira; _e2e_gh_host
  local pr=https://github.com/o/api/pull/1
  jq -n --arg s "$HEAD_SHA" --arg u "$pr" '{number: 1, url: $u, state: "OPEN", isDraft: true, headRefOid: $s,
    headRefName: "ai/EX-1-csv", baseRefName: "main", mergeable: "MERGEABLE", files: [], statusCheckRollup: [],
    reviews: [], comments: []}' > "$T/pr.json"
  jq -n --arg u "$pr" '[{url: $u, title: "CSV export", headRefName: "ai/EX-1-csv"},
    {url: "https://github.com/o/api/pull/2", title: "Other", headRefName: "ai/EX-12-other"}]' > "$T/pr-list.json"
  _e2e_front "$pr"
  assert_contains "$(cat "$T/pr-comments.txt")" "factory:verdict value=approve sha=$HEAD_SHA"
  # the ticket's PR is found on GitHub by its branch name, as for a PR a person opened
  assert_eq "$pr" "$(python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib'); from factory import worker
w = worker.Worker('L5', 'sample'); print(' '.join(w.find_prs(w.tracker.get('EX-1'))))")"
  assert_contains "$(cat "$T/gh.log")" "pr list -R o/api --search EX-1"
  local m; m="$(_e2e_merge)"
  jq --arg m "$m" '.state = "MERGED" | .mergeCommit = {oid: $m}' "$T/pr.json" > "$T/pr2.json" && mv "$T/pr2.json" "$T/pr.json"
  _e2e_back EX-1
  assert_not_contains "$(cat "$JD/requests.log")" "/transitions"   # no mirror, and a person closes
  assert_eq "done open" "$("${A[@]}" get EX-1 | jq -r '.status + " " + .state')"
}

test_e2e_github_gitlab() {
  _e2e https://gitlab.com/g/api.git; fake_gh_issues "$T/bin"; fake_glab "$T/bin"
  yq -i '.tracker = {"type": "github", "repo": "o/r"}' "$WS/.factory/repos.yaml"
  echo '[{"number": 1, "title": "CSV export", "body": "Add CSV export.", "labels": []}]' > "$T/gh/issues.json"
  A=("$FACTORY_ROOT/trackers/github/adapter" --workspace "$WS")
  _e2e_mr '.'
  _e2e_front https://gitlab.com/g/api/-/merge_requests/1
  assert_contains "$(cat "$T/glab.log")" "mr update 1 -R g/api --ready"   # the factory un-drafts by default
  assert_contains "$(cat "$T/glab.log")" "projects/g%2Fapi/merge_requests/1/notes"
  local m; m="$(_e2e_merge)"
  _e2e_mr ".state = \"merged\" | .merge_commit_sha = \"$m\""
  _e2e_back 1
  assert_not_contains "$(cat "$T/glab.log")" "mr merge"
  assert_eq CLOSED "$(jq -r '.[0].state' "$T/gh/issues.json")"
}
