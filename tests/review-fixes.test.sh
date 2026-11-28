#!/usr/bin/env bash
# Regression tests for the final-review findings (C1-C2, I1-I9).

G="$FACTORY_ROOT/guards"
_repo_with_origin() { local t; t="$(mktmp)"; make_repo "$t/r"; make_bare_from "$t/r" "$t/r.git"; cd "$t/r"; }
_deny() { assert_exit 2 "$G/check-git-command" "$1"; }
_allow() { assert_exit 0 "$G/check-git-command" "$1"; }

# C1 abbreviated long options
test_c1_abbrev_no_verify_denied() { _repo_with_origin; _deny "git commit --no-verif -m x"; _deny "git push --no-ver origin feat"; }
test_c1_abbrev_force_denied() { _repo_with_origin; _deny "git push --forc origin feat"; _deny "git reset --har HEAD"; }

# C2 hook disabling, clusters, wrappers, newlines, aliases
test_c2_hookspath_denied() {
  _repo_with_origin
  _deny "git -c core.hooksPath=/dev/null commit -m x"
  _deny "git config core.hooksPath /dev/null"
  _deny "git config --local core.hookspath /tmp"
}
test_c2_short_cluster_force_denied() { _repo_with_origin; _deny "git push -fu origin feat"; _deny "git push -uf origin feat"; }
test_c2_wrappers_denied() {
  _repo_with_origin
  _deny "env git push origin main"
  _deny "command git push origin main"
  _deny "time git push origin main"
  _deny "FOO=1 nice -n 5 git push origin main"
  _deny "xargs git push origin main"
  _deny "bash -c 'git push origin main'"
  _deny "sh -c \"git push -f origin x\""
  _deny "(git push origin main)"
  _deny "echo \$(git push origin main)"
  _deny "{ git push origin main; }"
  _deny "if true; then git push origin main; fi"
}
test_c2_newline_denied() { _repo_with_origin; _deny $'echo hi\ngit push origin main'; }
test_c2_alias_denied() { _repo_with_origin; _deny "git -c alias.p=push p origin main"; _deny "git config alias.p push"; }
test_c2_heredoc_commit_allowed() {
  _repo_with_origin
  _allow $'git commit -m "$(cat <<\'EOF\'\nfix: thing (with parens)\nEOF\n)"'
  _allow "git commit -m 'never git push origin main'"
}
test_c2_gh_merge_variants_denied() { _repo_with_origin; _deny "gh -R o/r pr merge 3"; _deny "gh api -X PUT repos/o/r/pulls/3/merge"; }

# I1 default branch unknown → fail closed / repos.yaml
test_i1_master_without_origin_head_denied() {
  local t; t="$(mktmp)"; make_repo "$t/r" master; cd "$t/r"
  _deny "git push origin master"
  _deny "git push https://example.invalid/r.git master"
}
test_i1_repos_yaml_branch_used() {
  local t; t="$(mktmp)"; WS="$t/ws"
  make_workspace "$WS" '[{"name":"api","url":"file:///x","branch":"trunk"}]'
  make_repo "$WS/repos/api" trunk; cd "$WS/repos/api"
  _deny "git push origin trunk"
}
test_i1_prepush_without_origin_head() {
  local t; t="$(mktmp)"
  git init -q --bare "$t/r.git"; git init -q "$t/w"; cd "$t/w"
  git -c user.name=t -c user.email=t@e commit -q --allow-empty -m x
  git branch -M master
  git remote add up "$t/r.git"; git config core.hooksPath "$FACTORY_ROOT/githooks"
  assert_exit 1 git push -q up master
}

# I2 guard follows cd / -C / hook cwd
test_i2_cd_and_dash_c_followed() {
  local t; t="$(mktmp)"; make_repo "$t/main"; make_bare_from "$t/main" "$t/main.git"
  make_repo "$t/feat"; make_bare_from "$t/feat" "$t/feat.git"; git -C "$t/feat" switch -q -c feature
  cd "$t/feat"
  _deny "cd $t/main && git push"
  _deny "git -C $t/main push"
}
test_i2_hook_uses_cwd() {
  local t; t="$(mktmp)"; make_repo "$t/main"; make_bare_from "$t/main" "$t/main.git"
  cd /
  local rc=0; jq -n --arg cwd "$t/main" '{tool_name:"Bash", cwd:$cwd, tool_input:{command:"git push"}}' \
    | "$FACTORY_ROOT/adapters/claude/hooks/pretooluse.sh" 2>/dev/null || rc=$?
  assert_eq 2 "$rc"
}

# I3 guardrail config is protected during factory runs
test_i3_guardrail_files_protected_in_runs() {
  local t; t="$(mktmp)"; WS="$t/ws"
  make_workspace "$WS" '[{"name":"api","url":"file:///x","branch":"main"}]'
  assert_exit 0 "$G/check-protected-path" "$WS/repos.yaml"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$WS/repos.yaml"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$WS/AGENTS.md"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$WS/docs/agents/triage-labels.md"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$FACTORY_ROOT/githooks/pre-commit"
}
test_i3_codex_no_writable_factory_dir() {
  local t; t="$(mktmp)"
  export FACTORY_PRODUCTS_DIR="$t/products" FACTORY_RUNS_DIR="$t/runs"
  make_workspace "$t/products/p" '[{"name":"api","url":"file:///x","branch":"main"}]'
  make_repo "$t/products/p/repos/api"
  mkdir -p "$t/bin"; printf '#!/bin/sh\nprintf "%%s\\n" "$@" > %s/argv\n' "$t" > "$t/bin/codex"; chmod +x "$t/bin/codex"
  PATH="$t/bin:$PATH" "$FACTORY_ROOT/bin/factory-run" --agent codex --step L4 --ticket 1 p/api
  assert_not_contains "$(cat "$t/argv")" "--add-dir"$'\n'"$FACTORY_ROOT"
}

# I4 renames out of protected paths
test_i4_rename_out_of_protected_blocked() {
  local t; t="$(mktmp)"; WS="$t/ws"
  make_workspace "$WS" '[{"name":"api","url":"file:///x","branch":"main"}]'
  yq -i '.protected = ["**/migrations/**"]' "$WS/repos.yaml"
  make_repo "$WS/repos/api"; cd "$WS/repos/api"
  mkdir migrations; printf 'create table x;\n' > migrations/001.sql; commit_all . add
  git config core.hooksPath "$FACTORY_ROOT/githooks"
  git mv migrations/001.sql moved.sql
  assert_exit 1 git -c user.name=t -c user.email=t@e commit -q -m mv
}

# I5 bootstrap failures are reported, others still processed, exit non-zero
test_i5_unclonable_repo_reported() {
  local T; T="$(mktmp)"; mkdir -p "$T/remotes"
  make_repo "$T/src/good"; git clone -q --bare "$T/src/good" "$T/remotes/good.git"
  make_workspace "$T/src/ws" "[{\"name\":\"bad\",\"url\":\"file://$T/remotes/missing.git\",\"branch\":\"main\"},{\"name\":\"good\",\"url\":\"file://$T/remotes/good.git\",\"branch\":\"main\"}]"
  git clone -q --bare "$T/src/ws" "$T/remotes/ws.git"
  local out rc=0; out="$("$FACTORY_ROOT/bin/bootstrap.sh" "file://$T/remotes/ws.git" --products-dir "$T/p" 2>&1)" || rc=$?
  assert_eq 1 "$rc"
  assert_contains "$out" "failed"
  assert_file "$T/p/ws/repos/good/README.md"
}
test_i5_diverged_repo_reported() {
  local T; T="$(mktmp)"; mkdir -p "$T/remotes"
  make_repo "$T/src/a"; git clone -q --bare "$T/src/a" "$T/remotes/a.git"
  make_workspace "$T/src/ws" "[{\"name\":\"a\",\"url\":\"file://$T/remotes/a.git\",\"branch\":\"main\"}]"
  git clone -q --bare "$T/src/ws" "$T/remotes/ws.git"
  "$FACTORY_ROOT/bin/bootstrap.sh" "file://$T/remotes/ws.git" --products-dir "$T/p" >/dev/null 2>&1
  git -C "$T/p/ws/repos/a" -c user.name=t -c user.email=t@e commit -q --allow-empty --no-verify -m local
  echo x > "$T/src/a/x"; commit_all "$T/src/a" up; git -C "$T/src/a" push -q "$T/remotes/a.git" main
  local out rc=0; out="$("$FACTORY_ROOT/bin/bootstrap.sh" "file://$T/remotes/ws.git" --products-dir "$T/p" 2>&1)" || rc=$?
  assert_eq 1 "$rc"
  assert_contains "$out" "failed"
}
test_i5_bad_repo_name_rejected() {
  local d; d="$(mktmp)/ws"
  make_workspace "$d" '[{"name":"../evil","url":"file:///x","branch":"main"}]'
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  local out; out="$(validate_workspace "$d" 2>&1 || true)"
  assert_contains "$out" "invalid: repo name ../evil"
}

# I6 workspace must ignore repos/
test_i6_skeleton_ignores_repos() { assert_contains "$(cat "$FACTORY_ROOT/templates/workspace-skeleton/.gitignore")" "/repos/*"; }
test_i6_validate_requires_repos_ignored() {
  local d; d="$(mktmp)/ws"
  make_workspace "$d" '[{"name":"a","url":"file:///x","branch":"main"}]'
  printf '' > "$d/.gitignore"
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  local out; out="$(validate_workspace "$d" 2>&1 || true)"
  assert_contains "$out" "invalid: repos/ is not gitignored"
}

# I7 binary conflict does not abort
test_i7_binary_conflict_is_conflict() {
  local out; out="$(cd "$FACTORY_ROOT/bin/lib" && python3 -c '
import skillsync as s
print(s.file_status(b"\x00base", b"\x00ours", b"\x00theirs")[0])')"
  assert_eq conflict "$out"
}

# I8 read-only steps: edits go only to the result folder (guard), multi-file edit tools are off
test_i8_claude_readonly_disallows_edits() {
  local t; t="$(mktmp)"
  export FACTORY_PRODUCTS_DIR="$t/products" FACTORY_RUNS_DIR="$t/runs"
  make_workspace "$t/products/p" '[{"name":"api","url":"file:///x","branch":"main"}]'
  mkdir -p "$t/bin"; printf '#!/bin/sh\nprintf "%%s\\n" "$@" > %s/argv\n' "$t" > "$t/bin/claude"; chmod +x "$t/bin/claude"
  PATH="$t/bin:$PATH" "$FACTORY_ROOT/bin/factory-run" --agent claude --step L2 --ticket 1 p
  local a; a="$(cat "$t/argv")"
  assert_contains "$a" "--permission-mode"$'\n'"dontAsk"
  assert_contains "$a" "--disallowedTools"$'\n'"MultiEdit,NotebookEdit"
}

# I9 hook fails closed
test_i9_hook_fails_closed_on_bad_yaml() {
  local t; t="$(mktmp)"; mkdir -p "$t/ws/repos/api"; printf 'repos: [\n' > "$t/ws/repos.yaml"
  local rc=0; jq -n --arg f "$t/ws/repos/api/x" '{tool_name:"Edit", tool_input:{file_path:$f}}' \
    | "$FACTORY_ROOT/adapters/claude/hooks/pretooluse.sh" 2>/dev/null || rc=$?
  assert_eq 2 "$rc"
}
test_i9_protected_string_not_split() {
  local t; t="$(mktmp)"; WS="$t/ws"
  make_workspace "$WS" '[{"name":"api","url":"file:///x","branch":"main"}]'
  yq -i '.protected = "secret/**"' "$WS/repos.yaml"
  assert_exit 0 "$G/check-protected-path" "$WS/repos/api/ok.txt"
  assert_exit 2 "$G/check-protected-path" "$WS/secret/x"
}

# I10 allowlists match skills
test_i10_allowlists() {
  local y="$FACTORY_ROOT/workflows/steps.yaml"
  assert_contains "$(yq '.steps.L6.commands | join(",")' "$y")" "gh pr checkout"
  assert_contains "$(yq '.steps.L4.commands | join(",")' "$y")" "gh pr create"
  # BR-19: no agent allowlist can change labels or ticket state
  assert_eq "" "$(yq '[.steps[].commands[] | select(test("issue edit|issue close|label|pr merge"))] | join(",")' "$y")"
}
