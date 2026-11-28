#!/usr/bin/env bash
# Guardrails, contract v2, dashboard and automation templates added for architecture 1.0.

G="$FACTORY_ROOT/guards"

_ws() {
  T="$(mktmp)"; WS="$T/ws"
  make_v2_workspace "$WS" '[{"name":"api","url":"file:///x","branch":"main"}]'
  mkdir -p "$WS/repos/api"
}

# ---------------------------------------------------------------- guards (BR-7, BR-17, BR-19)

test_agents_cannot_change_labels_or_close() {
  local c
  for c in "gh issue edit 4 --add-label approved" "gh issue edit 4 --remove-label=in-review" "gh label create x" \
           "gh issue close 4" "gh pr close 2" "gh issue create --title t --label bug" \
           "gh api -X POST repos/o/r/issues/4/labels -f labels[]=x" "cd /tmp && gh issue edit 1 --add-label done"; do
    FACTORY_RUN=1 assert_exit 2 "$G/check-git-command" "$c"
  done
  FACTORY_RUN=1 assert_exit 0 "$G/check-git-command" "gh issue comment 4 --body-file x.md"
  assert_exit 0 "$G/check-git-command" "gh issue edit 4 --add-label approved"   # people may
}

test_policy_and_ci_protected_in_runs() {
  _ws
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$WS/factory-policy.yaml"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$WS/CODEOWNERS"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$WS/repos/api/.github/workflows/ci.yml"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$WS/repos/api/.gitlab-ci.yml"
  FACTORY_RUN=1 assert_exit 0 "$G/check-protected-path" "$WS/repos/api/src/app.py"
  assert_exit 0 "$G/check-protected-path" "$WS/repos/api/.github/workflows/ci.yml"   # people may
}

test_read_only_steps_write_only_results() {
  _ws
  mkdir -p "$T/result"
  FACTORY_RUN=1 FACTORY_EDIT=false FACTORY_RESULT_DIR="$T/result" assert_exit 2 "$G/check-protected-path" "$WS/repos/api/a.py"
  FACTORY_RUN=1 FACTORY_EDIT=false FACTORY_RESULT_DIR="$T/result" assert_exit 0 "$G/check-protected-path" "$T/result/result.json"
  FACTORY_RUN=1 FACTORY_EDIT=true FACTORY_RESULT_DIR="$T/result" assert_exit 0 "$G/check-protected-path" "$WS/repos/api/a.py"
}

test_claude_hook_blocks_label_edit_in_run() {
  local rc=0
  jq -n '{tool_name:"Bash", tool_input:{command:"gh issue edit 1 --add-label approved"}}' \
    | FACTORY_RUN=1 "$FACTORY_ROOT/adapters/claude/hooks/pretooluse.sh" 2>/dev/null || rc=$?
  assert_eq 2 "$rc"
}

# ---------------------------------------------------------------- contract v2

test_v2_workspace_valid() {
  _ws
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  assert_exit 0 validate_workspace "$WS"
}

test_v2_requires_tracker_policy_owner_and_all_labels() {
  _ws
  yq -i 'del(.tracker)' "$WS/repos.yaml"
  rm "$WS/CODEOWNERS"
  printf '| `triage` | `needs-triage` |\n' > "$WS/docs/agents/triage-labels.md"
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  local out rc=0; out="$(validate_workspace "$WS")" || rc=$?
  assert_eq 1 "$rc"
  assert_contains "$out" "tracker.type is required"
  assert_contains "$out" "CODEOWNERS must name the factory maintainer"
  assert_contains "$out" "does not map status awaiting-merge"
  rm "$WS/factory-policy.yaml"
  assert_contains "$(validate_workspace "$WS")" "missing: factory-policy.yaml"
}

test_v1_still_accepted() {
  local d; d="$(mktmp)/ws"
  make_workspace "$d" '[{"name":"a","url":"file:///x","branch":"main"}]'
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  assert_exit 0 validate_workspace "$d"
}

test_policy_only_tightens() {
  local out
  out="$(python3 -I - "$FACTORY_ROOT/bin/lib" <<'PY'
import sys; sys.path.insert(0, sys.argv[1])
from factory.config import Policy
p = Policy({"limits": {"review_cycles": 9, "implement_attempts": 1}, "eligible_sizes": ["XS", "M"]})
print(p.limits["review_cycles"], p.limits["implement_attempts"], ",".join(p.eligible_sizes), len(p.warnings))
PY
)"
  assert_eq "3 1 XS 2" "$out"
}

# ---------------------------------------------------------------- markers

test_markers_signed_and_verified() {
  local out
  out="$(FACTORY_SIGNING_KEY=k python3 -I - "$FACTORY_ROOT/bin/lib" <<'PY'
import os, sys; sys.path.insert(0, sys.argv[1])
from factory import markers
good = markers.fmt_json("report", {"step": "L5", "summary": "a --> b"})
forged = good.replace('"L5"', '"L8"')
print(markers.parse(good)[0].trusted(), markers.parse(forged)[0].trusted(), markers.parse(good)[0]["summary"])
os.environ["FACTORY_SIGNING_KEY"] = "other"
print(markers.parse(good)[0].trusted())
PY
)"
  assert_eq $'True False a --> b\nFalse' "$out"
}

# ---------------------------------------------------------------- dashboard

test_dashboard_tokens_and_views() {
  _ws
  mkdir -p "$T/products"; mv "$WS" "$T/products/sample"; WS="$T/products/sample"
  export FACTORY_PRODUCTS_DIR="$T/products"
  printf 'x\n' > "$T/b"
  "$FACTORY_ROOT/trackers/local/adapter" --workspace "$WS" create --title "Waiting" --body-file "$T/b" --status needs-human >/dev/null
  local port=$(( 20000 + RANDOM % 20000 ))
  FACTORY_DASHBOARD_QUIET=1 FACTORY_DASHBOARD_TOKENS='{"sample":"tok"}' \
    "$FACTORY_ROOT/bin/factory-dashboard" --port "$port" --sync 3600 >/dev/null 2>&1 &
  local pid=$! i
  for i in $(seq 1 50); do curl -sf "http://127.0.0.1:$port/api/v1/health" >/dev/null && break; sleep 0.1; done
  local body='{"product":"sample","ticket":"1","run":"r-1","step":"L2","label_after":"needs-human","outcome":"to-human"}'
  local bad good needs page
  bad="$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Authorization: Bearer nope' -d "$body" "http://127.0.0.1:$port/api/v1/reports")"
  good="$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Authorization: Bearer tok' -d "$body" "http://127.0.0.1:$port/api/v1/reports")"
  needs="$(curl -sf "http://127.0.0.1:$port/api/v1/needs-person")"
  page="$(curl -sf "http://127.0.0.1:$port/p/sample")"
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null || true
  assert_eq 403 "$bad"
  assert_eq 202 "$good"
  assert_eq needs-human "$(jq -r '.[0].status' <<<"$needs")"
  assert_contains "$page" "L1 Intake"
}

test_dashboard_once_rebuilds_from_tracker() {
  _ws
  mkdir -p "$T/products"; mv "$WS" "$T/products/sample"; WS="$T/products/sample"
  export FACTORY_PRODUCTS_DIR="$T/products"
  printf 'x\n' > "$T/b"
  "$FACTORY_ROOT/trackers/local/adapter" --workspace "$WS" create --title "Q" --body-file "$T/b" --status planned >/dev/null
  local out; out="$("$FACTORY_ROOT/bin/factory-dashboard" --once)"
  assert_eq 1 "$(jq '.pipelines.sample.columns[] | select(.step == "L4") | .queued | length' <<<"$out")"
}

# ---------------------------------------------------------------- automation mode

test_ops_render_workflows() {
  local d; d="$(mktmp)/ops"; mkdir -p "$d"
  cp -R "$FACTORY_ROOT/templates/factory-ops/." "$d/"
  "$FACTORY_ROOT/bin/factory-ops-render" "$d" >/dev/null
  local f
  for f in step-L1 step-L4 step-L8 step-L10 supervisor dashboard-deploy; do
    yq '.' "$d/.github/workflows/$f.yml" >/dev/null || _fail "$f.yml does not parse"
  done
  local w="$d/.github/workflows/step-L4.yml"
  assert_eq "[1, 2]" "$(yq -o=json -I=0 '.jobs.run.strategy.matrix.slot' "$w" | sed 's/,/, /')"
  assert_contains "$(cat "$w")" "factory/bin/factory-step L4"
  assert_contains "$(cat "$w")" "permission-pull-requests: write"
  assert_not_contains "$(cat "$d/.github/workflows/step-L2.yml")" "permission-contents: write"
  assert_contains "$(cat "$d/.github/workflows/step-L8.yml")" "permission-contents: write"
}

test_contract_check_works_when_sourced_from_zsh() {
  command -v zsh >/dev/null || return 0
  _ws
  sed -i '' '/`merging`/d' "$WS/docs/agents/triage-labels.md"
  local out; out="$(cd "$FACTORY_ROOT" && zsh -c "source bin/lib/contract.sh; validate_workspace '$WS'")" || true
  assert_contains "$out" "does not map status merging"
}
