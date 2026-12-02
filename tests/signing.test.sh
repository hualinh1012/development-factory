#!/usr/bin/env bash
# The signing key in local mode: read by command, warned about, rotated, never handed to an agent.

_setup() {
  T="$(mktmp)"
  export FACTORY_PRODUCTS_DIR="$T/products" FACTORY_RUNS_DIR="$T/runs" FACTORY_WORK_DIR="$T/work"
  unset FACTORY_SIGNING_KEY FACTORY_SIGNING_KEY_OLD FACTORY_SIGNING_KEY_CMD
  WS="$T/products/sample"; make_v2_workspace "$WS" '[{"name":"api","url":"file:///x","branch":"main"}]'
  fake_agent "$T/bin"; export PATH="$T/bin:$PATH"
  A=("$FACTORY_ROOT/trackers/local/adapter" --workspace "$WS")
  printf 'x\n' > "$T/b"; "${A[@]}" create --title t --body-file "$T/b" --status triage >/dev/null
}
_py() { python3 -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib'); from factory import markers; $1"; }

test_key_command_signs_and_never_reaches_the_agent() {
  _setup; export FACTORY_SIGNING_KEY_CMD='echo k-from-cmd'
  FAKE_ENV="$T/env" FAKE_RESULT='{"label":"wontfix","summary":"no"}' "$FACTORY_ROOT/bin/factory-step" L2 sample --agent claude >/dev/null 2>"$T/err"
  assert_contains "$("${A[@]}" get 1 | jq -r '.comments[-1].body')" " sig="
  assert_not_contains "$(cat "$T/env")" "k-from-cmd"; assert_not_contains "$(cat "$T/env")" "FACTORY_SIGNING_KEY"
  assert_eq "" "$(cat "$T/err")"
}
test_key_command_that_fails_stops_the_worker() {
  _setup; FACTORY_SIGNING_KEY_CMD='exit 3' assert_exit 1 "$FACTORY_ROOT/bin/factory-step" L1 sample
  assert_eq triage "$("${A[@]}" get 1 | jq -r .status)"
}
test_missing_key_warns() {
  _setup
  assert_contains "$("$FACTORY_ROOT/bin/factory-supervise" sample 2>&1 >/dev/null)" "no signing key"
  "$FACTORY_ROOT/bin/factory-step" L1 sample 2>/dev/null | jq . >/dev/null     # stdout stays JSON
}
test_rotation_overlap() {
  _setup
  local m; m="$(FACTORY_SIGNING_KEY=old _py "print(markers.fmt('verdict', value='approve'))")"
  assert_eq True  "$(M="$m" FACTORY_SIGNING_KEY=new FACTORY_SIGNING_KEY_OLD=old _py "import os; print(markers.parse(os.environ['M'])[0].trusted())")"
  assert_eq False "$(M="$m" FACTORY_SIGNING_KEY=new _py "import os; print(markers.parse(os.environ['M'])[0].trusted())")"
  local n; n="$(FACTORY_SIGNING_KEY=new FACTORY_SIGNING_KEY_OLD=old _py "print(markers.fmt('verdict', value='approve'))")"
  assert_eq False "$(M="$n" FACTORY_SIGNING_KEY=old _py "import os; print(markers.parse(os.environ['M'])[0].trusted())")"
}
