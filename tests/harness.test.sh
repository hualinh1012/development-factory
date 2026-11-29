#!/usr/bin/env bash
# Tests for the test harness itself.

test_assert_eq_passes() {
  assert_eq "a" "a"
}

test_make_repo_has_commit() {
  local d; d="$(mktmp)/r"
  make_repo "$d"
  assert_exit 0 git -C "$d" rev-parse HEAD
}

test_make_workspace_writes_repos_yaml() {
  local d; d="$(mktmp)/ws"
  make_workspace "$d" '[{"name":"api","url":"file:///nowhere/api.git","branch":"main"}]'
  assert_eq "1" "$(yq '.contract_version' "$d/.factory/repos.yaml")"
  assert_eq "api" "$(yq '.repos[0].name' "$d/.factory/repos.yaml")"
}
