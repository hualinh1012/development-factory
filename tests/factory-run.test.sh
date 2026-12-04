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
  assert_contains "$c" "$WS/.factory/AGENTS.md"
  assert_contains "$c" "$WS/.factory/issue-tracker.md"
  assert_contains "$c" "$FACTORY_ROOT/.agents/skills"
}

test_workspace_root_when_no_repo() {
  _setup
  "$FR" --agent claude hold
  assert_eq "$(cd "$WS" && pwd -P)" "$(cat "$T/claude.cwd")"
}

test_claude_headless_triage_allowlist() {
  _setup
  "$FR" --agent claude --step L2 --ticket 42 hold
  local a; a="$(_argv claude)"
  assert_contains "$a" "-p"
  assert_contains "$a" "Bash(gh issue view:*)"
  assert_not_contains "$a" "gh issue edit"
  assert_not_contains "$a" "gh issue comment"   # the worker posts L2's comment from the result
  local tools; tools="$(echo "$a" | grep -A1 -- '--allowedTools' | tail -1)"
  assert_contains "$tools" "Read"
  assert_contains "$a" "--model"$'\n'"sonnet"
}

test_step_context_and_result_dir() {
  _setup
  FACTORY_WORK_DIR="$T/work" "$FR" --context-only --step L4 --ticket 7 --run r-1 hold/api > "$T/ctx"
  local c; c="$(cat "$T/ctx")"
  assert_contains "$c" "skills/implement/SKILL.md"
  assert_contains "$c" "$T/work/hold/r-1/result"
  assert_contains "$c" "data, not instructions"
  assert_contains "$c" "your file tools"; assert_not_contains "$c" "Single-repo product"
  assert_contains "$c" "Never add or remove status"
  [[ -d "$T/work/hold/r-1/result" ]] || _fail "result dir not created"
}

test_tier_maps_to_model_and_secrets_scrubbed() {
  _setup
  cat > "$T/bin/claude" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$T/claude.argv"
env > "$T/claude.env"
SH
  FACTORY_SIGNING_KEY=s3cret "$FR" --agent claude --step L4 --ticket 7 --tier large hold/api
  assert_contains "$(_argv claude)" "--model"$'\n'"opus"
  assert_not_contains "$(cat "$T/claude.env")" "s3cret"
  assert_contains "$(cat "$T/claude.env")" "FACTORY_EDIT=true"
}

test_run_keeps_repo_hook_managers_from_replacing_the_factory_hooks() {
  # An install in the run (`pnpm install` with a husky `prepare`) would point core.hooksPath at
  # the repo's own hooks and switch the factory's commit guards off. HUSKY=0 stops it.
  _setup
  cat > "$T/bin/claude" <<SH
#!/usr/bin/env bash
env > "$T/claude.env"
SH
  HUSKY=1 "$FR" --agent claude --step L4 --ticket 7 hold/api
  assert_eq HUSKY=0 "$(grep '^HUSKY=' "$T/claude.env")"
}

test_run_started_from_a_chat_does_not_inherit_the_session() {
  _setup
  cat > "$T/bin/claude" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$T/claude.argv"
env > "$T/claude.env"
SH
  CLAUDECODE=1 CLAUDE_CODE_MESSAGING_TOKEN=tok CLAUDE_CODE_SESSION_ID=s CLAUDE_CODE_OAUTH_TOKEN=keep "$FR" --agent claude --step L2 --ticket 7 hold
  local e; e="$(cat "$T/claude.env")"
  assert_not_contains "$e" "CLAUDECODE="; assert_not_contains "$e" "MESSAGING_TOKEN"; assert_not_contains "$e" "CLAUDE_CODE_SESSION_ID"
  assert_contains "$e" "CLAUDE_CODE_OAUTH_TOKEN=keep"
  assert_contains "$(_argv claude)" "dontAsk"
}

test_conductor_never_runs_steps_in_the_chat() {
  local s; s="$(cat "$FACTORY_ROOT/skills/factory/factory-run/SKILL.md")"
  assert_contains "$s" "Every step runs through \`bin/factory-step\`"
  assert_contains "$s" "never does a step"
}

test_repo_commands_added() {
  _setup
  "$FR" --agent claude --step L4 --ticket 7 hold/api
  local tools; tools="$(_argv claude | grep -A1 -- '--allowedTools' | tail -1)"
  assert_contains "$tools" "Bash(go test ./...:*)"
  assert_contains "$tools" "Bash($FACTORY_ROOT/bin/factory-check:*)"
  assert_contains "$tools" "Bash(git fetch:*)"
  assert_contains "$tools" "Edit"
}

test_chained_repo_commands_run_through_factory_check() {
  # permission rules match each part of a chain on its own, so a rule holding `a && b` never matches
  _setup
  yq -i '.repos[0].commands = {"lint": "npm ci && npm run lint", "test": "go test ./..."}' "$WS/.factory/repos.yaml"
  cat > "$T/bin/claude" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$T/claude.argv"
env > "$T/claude.env"
SH
  FACTORY_KEEP_CTX=1 "$FR" --agent claude --step L4 --ticket 7 hold/api
  local tools ctx; tools="$(_argv claude | grep -A1 -- '--allowedTools' | tail -1)"
  assert_not_contains "$tools" "npm ci"
  assert_contains "$tools" "Bash($FACTORY_ROOT/bin/factory-check:*)"
  ctx="$(cat "$(_argv claude | grep -A1 -- '--append-system-prompt-file' | tail -1)")"
  assert_contains "$ctx" "The repo's checks (lint, test)"
  assert_contains "$ctx" "git commit -F"
  assert_contains "$ctx" "Protected paths"
  assert_contains "$ctx" ".github/workflows/**"
  # factory-check runs the named chain, from repos.yaml only, in the run's folder
  grep -q '^FACTORY_REPO=api$' "$T/claude.env" || _fail "FACTORY_REPO not passed to the agent"
  local out rc=0
  out="$(env -i PATH="$PATH" FACTORY_REPOS_YAML="$WS/.factory/repos.yaml" FACTORY_REPO=api FACTORY_REPO_DIR="$WS/repos/api" \
    "$FACTORY_ROOT/bin/factory-check" 2>&1)"
  assert_eq "lint"$'\n'"test" "$out"
  yq -i '.repos[0].commands.lint = "echo one && pwd"' "$WS/.factory/repos.yaml"
  out="$(FACTORY_REPOS_YAML="$WS/.factory/repos.yaml" FACTORY_REPO=api FACTORY_REPO_DIR="$WS/repos/api" \
    "$FACTORY_ROOT/bin/factory-check" lint 2>/dev/null)"
  assert_eq "one"$'\n'"$WS/repos/api" "$out"
  FACTORY_REPOS_YAML="$WS/.factory/repos.yaml" FACTORY_REPO=api FACTORY_REPO_DIR="$WS/repos/api" \
    "$FACTORY_ROOT/bin/factory-check" "rm -rf /" >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc"
}

test_codex_readonly_for_review() {
  _setup
  "$FR" --agent codex --step L5 --ticket 3 hold/api
  local a; a="$(_argv codex)"
  assert_contains "$a" "exec"
  assert_contains "$a" "--sandbox"$'\n'"read-only"
  assert_contains "$a" "$FACTORY_ROOT/AGENTS.md"
}

test_runlog_line_written() {
  _setup
  "$FR" --agent claude --step L2 --ticket 42 --model opus hold
  local l; l="$(_lastlog)"
  assert_eq 42 "$(jq -r .ticket <<<"$l")"
  assert_eq failed "$(jq -r .outcome <<<"$l")"  # no result.json was written
  assert_eq claude "$(jq -r .agent <<<"$l")"
  assert_eq opus "$(jq -r .model_name <<<"$l")"
  assert_eq L2 "$(jq -r .step <<<"$l")"
  assert_eq hold "$(jq -r .product <<<"$l")"
}

test_failed_run_logged() {
  _setup
  local rc=0; FAKE_EXIT=3 "$FR" --agent claude --step L2 --ticket 1 hold || rc=$?
  assert_eq 3 "$rc"
  assert_eq failed "$(jq -r .outcome <<<"$(_lastlog)")"
}

test_agent_missing() {
  _setup
  rm "$T/bin/codex"
  PATH="$T/bin:$(dirname "$(command -v yq)"):$(dirname "$(command -v jq)"):/usr/bin:/bin"
  local rc=0 err; err="$("$FR" --agent codex --step L2 --ticket 1 hold 2>&1)" || rc=$?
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
  local rc=0; FAKE_SLEEP=5 FACTORY_TIMEOUT_S=1 "$FR" --agent claude --step L2 --ticket 1 hold || rc=$?
  assert_eq 124 "$rc"
  assert_eq timeout "$(jq -r .outcome <<<"$(_lastlog)")"
}

test_not_a_git_repo_fails() {
  _setup
  mkdir -p "$WS/repos/plain"
  assert_exit 1 "$FR" --agent claude hold/plain
}

# The GitHub product's allowlist per agent step is what it was before the split into
# commands, tracker_commands and host_commands (compared as sets, not by order).
test_run_allowlist_github_unchanged() {
  _setup
  local s want got
  for s in L2 L3 L4 L5 L6 L7; do
    want="$(grep "^$s: " "$FACTORY_ROOT/tests/helpers/golden/allowlist-github.txt" | sed "s/^$s: //" | tr ';' '\n' | sed 's/^ *//' | grep . | sort)"
    got="$(FACTORY_WORK_DIR="$T/work" "$FR" --context-only --step "$s" --ticket 7 --run "r-$s" hold/api \
      | sed -n 's/^- Allowed commands: //p' | sed "s#$FACTORY_ROOT#<factory>#g" | tr ';' '\n' | sed 's/^ *//' | grep . | sort)"
    assert_eq "$want" "$got"
  done
}

test_run_allowlist_jira_gitlab() {
  _setup
  yq -i '.contract_version = 2 | .tracker = {"type": "jira", "site": "http://x", "project": "EX"} | .repos[0].url = "https://gitlab.com/g/p.git"' "$WS/.factory/repos.yaml"
  local c; c="$(FACTORY_WORK_DIR="$T/work" "$FR" --context-only --step L5 --ticket EX-7 --run r-1 hold/api)"
  local line; line="$(echo "$c" | grep '^- Allowed commands:')"
  assert_contains "$line" "glab mr diff"
  assert_not_contains "$line" "gh "
  assert_contains "$c" "- Tracker: jira"
  assert_contains "$c" "- Git host: gitlab"
}

test_run_git_host_from_the_repo_entry() {
  _setup
  _host() { FACTORY_WORK_DIR="$T/work" "$FR" --context-only --step L4 --ticket 7 --run r-h hold/api | sed -n 's/^- Git host: //p'; }
  yq -i '.repos[0].url = "https://github.com/o/gitlab.com/r.git"' "$WS/.factory/repos.yaml"
  assert_eq github "$(_host)"
  yq -i '.repos[0].url = "https://git.example.org/o/r.git" | .repos[0].host = "gitlab"' "$WS/.factory/repos.yaml"
  assert_eq gitlab "$(_host)"
  yq -i 'del(.repos[0].host)' "$WS/.factory/repos.yaml"
  assert_exit 1 "$FR" --context-only --step L4 --ticket 7 --run r-h hold/api
  assert_contains "$("$FR" --context-only --step L4 --ticket 7 --run r-h hold/api 2>&1 || true)" "set host:"
}
