#!/usr/bin/env bash
# Tests for bin/factory-run with fake agent binaries.

FR="$FACTORY_ROOT/bin/factory-run"

# Fake product tree under a temp products dir + fake agents on PATH.
_setup() {
  T="$(mktmp)"
  export FACTORY_PRODUCTS_DIR="$T/products" FACTORY_RUNS_DIR="$T/runs"
  WS="$T/products/hold"
  make_workspace "$WS" '[{"name":"api","url":"file:///x","branch":"main","commands":{"test":"go test ./..."}}]'
  make_repo "$WS/repos/api"
  mkdir -p "$T/bin"
  local a
  for a in claude codex; do
    cat > "$T/bin/$a" <<SH
#!/usr/bin/env bash
pwd > "$T/$a.cwd"
printf '%s\n' "\$@" > "$T/$a.argv"
[[ -n "\${FAKE_SLEEP:-}" ]] && sleep "\$FAKE_SLEEP"
exit "\${FAKE_EXIT:-0}"
SH
    chmod +x "$T/bin/$a"
  done
  export PATH="$T/bin:$PATH"
}

_argv() { cat "$T/$1.argv"; }
_lastlog() { tail -1 "$T"/runs/*.jsonl; }

test_claude_interactive_args() {
  _setup
  "$FR" --agent claude hold/api
  local a; a="$(_argv claude)"
  assert_contains "$a" "--add-dir"$'\n'"$FACTORY_ROOT"
  assert_contains "$a" "--add-dir"$'\n'"$WS"
  assert_contains "$a" "--settings"
  assert_contains "$a" "--append-system-prompt-file"
  assert_eq "$(cd "$WS/repos/api" && pwd -P)" "$(cat "$T/claude.cwd")"
}

test_context_file_lists_layers() {
  _setup
  "$FR" --agent claude hold/api
  local ctx; ctx="$(_argv claude | grep -A1 -- '--append-system-prompt-file' | tail -1)"
  # context file is removed after the run; factory-run keeps a copy when FACTORY_KEEP_CTX=1
  FACTORY_KEEP_CTX=1 "$FR" --agent claude hold/api
  ctx="$(_argv claude | grep -A1 -- '--append-system-prompt-file' | tail -1)"
  local c; c="$(cat "$ctx")"
  assert_contains "$c" "$FACTORY_ROOT/AGENTS.md"
  assert_contains "$c" "$WS/AGENTS.md"
  assert_contains "$c" "$WS/docs/agents/issue-tracker.md"
  assert_contains "$c" "$FACTORY_ROOT/.agents/skills"
}

test_workspace_root_when_no_repo() {
  _setup
  "$FR" --agent claude hold
  assert_eq "$(cd "$WS" && pwd -P)" "$(cat "$T/claude.cwd")"
}

test_claude_headless_triage_allowlist() {
  _setup
  "$FR" --agent claude --stage triage --ticket 42 hold
  local a; a="$(_argv claude)"
  assert_contains "$a" "-p"
  assert_contains "$a" "Bash(gh issue edit:*)"
  local tools; tools="$(echo "$a" | grep -A1 -- '--allowedTools' | tail -1)"
  assert_not_contains ",$tools," ",Edit,"
  assert_contains "$tools" "Read"
}

test_repo_commands_added() {
  _setup
  "$FR" --agent claude --stage implement --ticket 7 hold/api
  local tools; tools="$(_argv claude | grep -A1 -- '--allowedTools' | tail -1)"
  assert_contains "$tools" "Bash(go test ./...:*)"
  assert_contains "$tools" "Edit"
}

test_codex_readonly_for_review() {
  _setup
  "$FR" --agent codex --stage review --ticket 3 hold/api
  local a; a="$(_argv codex)"
  assert_contains "$a" "exec"
  assert_contains "$a" "--sandbox"$'\n'"read-only"
  assert_contains "$a" "$FACTORY_ROOT/AGENTS.md"
}

test_runlog_line_written() {
  _setup
  "$FR" --agent claude --stage triage --ticket 42 --model opus hold
  local l; l="$(_lastlog)"
  assert_eq 42 "$(jq -r .ticket <<<"$l")"
  assert_eq ok "$(jq -r .outcome <<<"$l")"
  assert_eq claude "$(jq -r .agent <<<"$l")"
  assert_eq opus "$(jq -r .model <<<"$l")"
  assert_eq triage "$(jq -r .stage <<<"$l")"
  assert_eq hold "$(jq -r .product <<<"$l")"
}

test_failed_run_logged() {
  _setup
  local rc=0; FAKE_EXIT=3 "$FR" --agent claude --stage triage --ticket 1 hold || rc=$?
  assert_eq 3 "$rc"
  assert_eq fail "$(jq -r .outcome <<<"$(_lastlog)")"
}

test_agent_missing() {
  _setup
  rm "$T/bin/codex"
  PATH="$T/bin:$(dirname "$(command -v yq)"):$(dirname "$(command -v jq)"):/usr/bin:/bin"
  local rc=0 err; err="$("$FR" --agent codex --stage triage --ticket 1 hold 2>&1)" || rc=$?
  assert_eq 127 "$rc"
  assert_contains "$err" "install"
  assert_eq agent-missing "$(jq -r .outcome <<<"$(_lastlog)")"
}

test_unknown_agent_rejected() {
  _setup
  assert_exit 1 "$FR" --agent nope hold
}

test_timeout() {
  _setup
  local rc=0; FAKE_SLEEP=5 FACTORY_TIMEOUT_S=1 "$FR" --agent claude --stage triage --ticket 1 hold || rc=$?
  assert_eq 124 "$rc"
  assert_eq timeout "$(jq -r .outcome <<<"$(_lastlog)")"
}

test_not_a_git_repo_fails() {
  _setup
  mkdir -p "$WS/repos/plain"
  assert_exit 1 "$FR" --agent claude hold/plain
}
