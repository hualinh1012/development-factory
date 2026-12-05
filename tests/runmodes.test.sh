#!/usr/bin/env bash
# Running the factory: readiness (bin/factory-doctor) and one ticket end to end (bin/factory-up --ticket).
# Local tracker and a fake agent. No network.

UP="$FACTORY_ROOT/bin/factory-up"
DOC="$FACTORY_ROOT/bin/factory-doctor"

_setup() {
  T="$(mktmp)"
  export FACTORY_PRODUCTS_DIR="$T/products" FACTORY_RUNS_DIR="$T/runs" FACTORY_WORK_DIR="$T/work"
  unset FACTORY_SIGNING_KEY FACTORY_SIGNING_KEY_CMD FACTORY_DASHBOARD_URL FACTORY_JIRA_EMAIL FACTORY_JIRA_API_TOKEN
  WS="$T/products/sample"
  make_v2_workspace "$WS" '[{"name":"api","url":"https://github.com/o/api","branch":"main","commands":{"test":"true"}}]' \
    "${POLICY:-policy_version: 1}"
  make_repo "$WS/repos/api"
  git -C "$WS/repos/api" config core.hooksPath "$FACTORY_ROOT/githooks"
  git -C "$WS/repos/api" config user.name test
  git -C "$WS/repos/api" config user.email test@example.com
  fake_agent "$T/bin"
  export PATH="$T/bin:$PATH" FACTORY_GH_TOKEN=bot-token
  A=("$FACTORY_ROOT/trackers/local/adapter" --workspace "$WS")
}

_new() { printf 'body\n' > "$T/body.md"; "${A[@]}" create --title "$1" --body-file "$T/body.md" | jq -r .id; }
_status() { "${A[@]}" get "$1" | jq -r '.status'; }

# ------------------------------------------------------------ factory-doctor

test_doctor_ready_with_warnings_only() {
  _setup
  local out; out="$("$DOC" --offline)"
  assert_contains "$out" "ready"
  assert_not_contains "$out" "not ready"
  assert_contains "$out" "signing key"
  assert_eq true "$("$DOC" --offline --json | jq -r .ready)"
}

test_doctor_checks_the_agent_is_signed_in() {
  _setup
  local out; out="$("$DOC" --offline)"
  assert_contains "$out" "agent claude sign-in"
}

test_doctor_fails_when_the_agent_is_signed_out_and_names_the_fix() {
  _setup
  local out rc=0; out="$(FAKE_LOGGED_IN=false "$DOC" --offline)" || rc=$?
  assert_eq 1 "$rc"
  assert_contains "$out" "agent claude sign-in"
  assert_contains "$out" "claude auth login"
  assert_contains "$out" "not ready"
}

test_doctor_fails_on_missing_hooks_and_names_the_fix() {
  _setup
  git -C "$WS/repos/api" config --unset core.hooksPath
  local out rc=0; out="$("$DOC" --offline)" || rc=$?
  assert_eq 1 "$rc"
  assert_contains "$out" "repo api hooks"
  assert_contains "$out" "config core.hooksPath $FACTORY_ROOT/githooks"
}

test_doctor_fails_without_a_git_identity_and_names_the_fix() {
  _setup
  git -C "$WS/repos/api" config --unset user.email
  local out rc=0; out="$(GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 "$DOC" --offline)" || rc=$?
  assert_eq 1 "$rc"
  assert_contains "$out" "repo api git identity"
  assert_contains "$out" "user.email unset"
  assert_contains "$out" 'git config --global user.email'
  assert_not_contains "$out" "user.name unset"
}

test_doctor_fails_on_uncloned_repo() {
  _setup
  rm -rf "$WS/repos/api"
  assert_eq fail "$("$DOC" --offline --json | jq -r '.checks[] | select(.check == "repo api") | .status' || true)"
}

test_doctor_jira_needs_both_credentials_and_prints_neither() {
  _setup
  yq -i '.tracker = {"type": "jira", "site": "https://x.atlassian.net", "project": "EX"}' "$WS/.factory/repos.yaml"
  export FACTORY_JIRA_EMAIL=me@example.com
  local out; out="$("$DOC" --offline --json || true)"
  assert_eq fail "$(jq -r '.checks[] | select(.check == "jira credentials") | .status' <<<"$out")"
  export FACTORY_JIRA_API_TOKEN=s3cret-token
  out="$("$DOC" --offline --json || true)"
  assert_eq ok "$(jq -r '.checks[] | select(.check == "jira credentials") | .status' <<<"$out")"
  assert_not_contains "$out" "s3cret-token"
  assert_not_contains "$out" "me@example.com"
}

test_doctor_signing_key_cmd_that_prints_nothing_fails() {
  _setup
  export FACTORY_SIGNING_KEY_CMD=true
  assert_eq fail "$("$DOC" --offline --json | jq -r '.checks[] | select(.check == "signing key") | .status')"
  export FACTORY_SIGNING_KEY_CMD='echo k3y'
  local out; out="$("$DOC" --offline --json)"
  assert_eq ok "$(jq -r '.checks[] | select(.check == "signing key") | .status' <<<"$out")"
  assert_not_contains "$out" "k3y"
}

test_doctor_unknown_agent_fails() {
  _setup
  assert_exit 1 "$DOC" --offline --agent nosuch
}

test_doctor_no_enabled_product_fails() {
  _setup
  enable_product "$WS" false
  assert_exit 1 "$DOC" --offline
}

# ------------------------------------------------------------ factory-up --ticket

test_ticket_runs_until_it_waits_on_a_person() {
  _setup
  local id; id="$(_new "CSV export")"
  "${A[@]}" set-status "$id" triage >/dev/null
  local out; out="$(FAKE_RESULT='{"label":"needs-info","summary":"q","comment":"Which format?"}' \
    "$UP" --product sample --ticket "$id")"
  assert_contains "$out" '"step":"L2"'
  assert_contains "$out" '"stop":"waits on reporter"'
  assert_eq needs-info "$(_status "$id")"
}

test_ticket_new_goes_through_intake_then_triage() {
  _setup
  local id; id="$(_new "CSV export")"
  local out; out="$(FAKE_RESULT='{"label":"wontfix","summary":"no"}' "$UP" --product sample --ticket "$id")"
  assert_contains "$out" '"step":"L1"'
  assert_contains "$out" '"step":"L2"'
  assert_contains "$out" '"stop":"finished"'
  assert_eq wontfix "$(_status "$id")"
}

test_ticket_is_claimed_even_when_the_queue_search_misses_it() {
  # A tracker's search can lag a label change (Jira's index) or cut the queue short; a named
  # ticket is read directly, so it is claimed anyway. Here it is the 21st in a 20-candidate list.
  _setup
  local i id
  for i in $(seq 1 20); do "${A[@]}" set-status "$(_new "older $i")" triage >/dev/null; done
  id="$(_new "CSV export")"
  "${A[@]}" set-status "$id" triage >/dev/null
  local out; out="$(FAKE_RESULT='{"label":"wontfix","summary":"no"}' "$UP" --product sample --ticket "$id" --steps L2)"
  assert_contains "$out" '"stop":"finished"'
  assert_eq wontfix "$(_status "$id")"
}

test_ticket_in_another_queue_is_not_claimed() {
  _setup
  local id; id="$(_new t)"
  "${A[@]}" set-status "$id" ready-for-agent >/dev/null
  local out; out="$("$FACTORY_ROOT/bin/factory-step" L2 sample --ticket "$id" --agent claude)"
  assert_eq nothing-to-do "$(jq -r .outcome <<<"$out")"
  assert_eq ready-for-agent "$(_status "$id")"
}

test_ticket_already_finished_runs_nothing() {
  _setup
  local id; id="$(_new t)"
  "${A[@]}" set-status "$id" done >/dev/null
  local out; out="$("$UP" --product sample --ticket "$id")"
  assert_contains "$out" '"stop":"finished"'
  assert_not_contains "$out" '"step"'
}

test_ticket_respects_steps_filter() {
  _setup
  local id; id="$(_new t)"
  "${A[@]}" set-status "$id" triage >/dev/null
  local out; out="$("$UP" --product sample --ticket "$id" --steps L3-L10)"
  assert_contains "$out" "L2 is not in --steps"
  assert_eq triage "$(_status "$id")"
}

test_ticket_stops_when_policy_hands_the_step_to_a_person() {
  POLICY=$'policy_version: 1\nsteps:\n  L2: {mode: off}' _setup
  local id; id="$(_new t)"
  "${A[@]}" set-status "$id" triage >/dev/null
  local out; out="$("$UP" --product sample --ticket "$id")"
  assert_contains "$out" "L2 did nothing: step mode is off"
}

test_ticket_needs_one_product() {
  _setup
  make_v2_workspace "$T/products/other" '[{"name":"api","url":"https://github.com/o/api","branch":"main"}]'
  assert_exit 1 "$UP" --ticket 1
}
