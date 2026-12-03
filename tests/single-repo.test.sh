#!/usr/bin/env bash
# Single-repo products: the code repo is its own workspace (`path: .` in repos.yaml).

G="$FACTORY_ROOT/guards"

# _single <dir>: a code repo that is also a contract-v2 workspace with a local tracker
_single() {
  local d="$1"
  make_v2_workspace "$d" '[{"name":"site","path":".","url":"file:///x","branch":"main","commands":{"test":"true","e2e":"true"},"protected":["infra/**"]}]'
  printf 'tickets/\n' > "$d/.gitignore"
  mkdir -p "$d/src" "$d/infra" && echo x > "$d/src/a.ts" && echo y > "$d/infra/main.tf"
  commit_all "$d" code
}

test_single_repo_passes_contract() {
  local d; d="$(mktmp)/site"; _single "$d"
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  assert_exit 0 validate_workspace "$d"
}

test_single_repo_must_be_alone_and_dot_only() {
  local d; d="$(mktmp)/site"; _single "$d"
  yq -i '.repos += [{"name":"other","url":"file:///y","branch":"main"}]' "$d/.factory/repos.yaml"
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  assert_contains "$(validate_workspace "$d")" "must be the only repo"
  yq -i 'del(.repos[1]) | .repos[0].path = "sub"' "$d/.factory/repos.yaml"
  assert_contains "$(validate_workspace "$d")" "may only be '.'"
}

test_single_repo_guards() {
  local d; d="$(mktmp)/site"; _single "$d"
  assert_exit 2 "$G/check-protected-path" "$d/infra/main.tf"                       # repo protected glob, for everyone
  assert_exit 0 "$G/check-protected-path" "$d/src/a.ts"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$d/.factory/factory-policy.yaml"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$d/.github/workflows/ci.yml"
  FACTORY_RUN=1 assert_exit 0 "$G/check-protected-path" "$d/src/a.ts"
}

test_single_repo_default_branch_from_repos_yaml() {
  local d; d="$(mktmp)/site"; _single "$d"
  ( cd "$d" && FACTORY_RUN=1 "$G/check-git-command" "git push origin main" ) && _fail "push to main allowed"
  ( cd "$d" && git switch -q -c feature && "$G/check-git-command" "git push -u origin feature" )
}

test_single_repo_launcher_and_worker_use_repo_root() {
  local t; t="$(mktmp)"
  export FACTORY_PRODUCTS_DIR="$t/products" FACTORY_RUNS_DIR="$t/runs" FACTORY_WORK_DIR="$t/work"
  local d="$t/products/site"; _single "$d"
  fake_agent "$t/bin"
  cat > "$t/bin/claude" <<SH
#!/usr/bin/env bash
pwd > "$t/cwd"
printf '%s' "\$FAKE_RESULT" > "\$FACTORY_RESULT_DIR/result.json"
SH
  chmod +x "$t/bin/claude"
  local A=("$FACTORY_ROOT/trackers/local/adapter" --workspace "$d")
  printf 'x\n' > "$t/b"
  "${A[@]}" create --title t --body-file "$t/b" --status planned >/dev/null
  PATH="$t/bin:$PATH" FAKE_RESULT='{"label":"in-review","summary":"PR","links":{"pr":"local/1"}}' \
    "$FACTORY_ROOT/bin/factory-step" L4 site --agent claude >/dev/null
  # its own worktree of that repo, not the shared checkout
  assert_contains "$(cat "$t/cwd")" "/work/site/r-"
  assert_eq "main" "$(git -C "$d" branch --show-current)"
  assert_eq 1 "$(git -C "$d" worktree list | wc -l | tr -d ' ')"   # removed when the run ended
  assert_eq in-review "$("${A[@]}" get 1 | jq -r .status)"
}

test_single_repo_bootstrap() {
  local t; t="$(mktmp)"
  _single "$t/src/site"
  git clone -q --bare "$t/src/site" "$t/site.git"
  "$FACTORY_ROOT/bin/bootstrap.sh" "$t/site.git" --products-dir "$t/products" >/dev/null
  assert_file "$t/products/site/.factory/repos.yaml"
  [[ ! -e "$t/products/site/repos/site" ]] || _fail "single repo cloned into repos/"
  assert_eq "$FACTORY_ROOT/githooks" "$(git -C "$t/products/site" config core.hooksPath)"
}

test_single_repo_release_branch_guarded_with_branch() {
  local d; d="$(mktmp)/site"; _single "$d"
  yq -i '.repos[0].branch = "develop" | .repos[0].release_branch = "main"' "$d/.factory/repos.yaml"
  assert_eq $'develop\nmain' "$("$G/default-branch" --remote "file:///x" "$d")"
  ( cd "$d" && "$G/check-git-command" "git push origin develop" ) && _fail "push to develop allowed"
  ( cd "$d" && "$G/check-git-command" "git push origin main" ) && _fail "push to main allowed"
  ( cd "$d" && git switch -q -c feature && "$G/check-git-command" "git push -u origin feature" )
}

test_subtask_branch_contract() {
  local d; d="$(mktmp)/site"; _single "$d"
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  yq -i '.repos[0].subtask_branch = "parent"' "$d/.factory/repos.yaml"
  assert_exit 0 validate_workspace "$d"
  yq -i '.repos[0].subtask_branch = "epic"' "$d/.factory/repos.yaml"
  assert_contains "$(validate_workspace "$d")" "subtask_branch 'epic' is not parent"
}

test_single_repo_release_branch_contract() {
  local d; d="$(mktmp)/site"; _single "$d"
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  yq -i '.repos[0].branch = "develop" | .repos[0].release_branch = "main"' "$d/.factory/repos.yaml"
  assert_exit 0 validate_workspace "$d"
  yq -i '.repos[0].release_branch = "develop"' "$d/.factory/repos.yaml"
  assert_contains "$(validate_workspace "$d")" "release_branch must differ from branch"
  yq -i '.repos[0].release_branch = ""' "$d/.factory/repos.yaml"
  assert_contains "$(validate_workspace "$d")" "release_branch is empty"
}
