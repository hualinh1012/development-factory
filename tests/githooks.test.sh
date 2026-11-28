#!/usr/bin/env bash
# Tests for githooks/: universal enforcement via core.hooksPath.

# A workspace with repo "api" (protected internal/wallet/**) cloned from a bare remote; cd into it.
_hooked_repo() {
  local t; t="$(mktmp)"
  WS="$t/ws"
  make_workspace "$WS" '[{"name":"api","url":"file:///x","branch":"main","protected":["internal/wallet/**"]}]'
  make_repo "$t/src"
  git clone -q --bare "$t/src" "$t/api.git"
  git clone -q "$t/api.git" "$WS/repos/api"
  cd "$WS/repos/api"
  git config user.name test; git config user.email test@example.com
  git config core.hooksPath "$FACTORY_ROOT/githooks"
}

test_hook_blocks_secret_commit() {
  _hooked_repo
  echo "k=AKIAABCDEFGHIJKLMNOP" > c.txt; git add c.txt
  assert_exit 1 git commit -q -m secret
}
test_hook_blocks_protected_commit() {
  _hooked_repo
  mkdir -p internal/wallet; echo x > internal/wallet/w.go; git add -A
  assert_exit 1 git commit -q -m wallet
}
test_hook_allows_clean_commit() {
  _hooked_repo
  echo x > ok.txt; git add ok.txt
  assert_exit 0 git commit -q -m ok
}
test_hook_blocks_push_to_main() {
  _hooked_repo
  echo x > ok.txt; git add ok.txt; git commit -q -m ok
  assert_exit 1 git push -q origin main
}
test_hook_blocks_force_push() {
  _hooked_repo
  git switch -q -c feat; echo a > a.txt; git add a.txt; git commit -q -m a
  git push -q origin feat
  git reset -q --soft HEAD~1; git commit -q -m rewritten
  assert_exit 1 git push -q --force origin feat
}
test_hook_allows_feature_push() {
  _hooked_repo
  git switch -q -c feat; echo a > a.txt; git add a.txt; git commit -q -m a
  assert_exit 0 git push -q origin feat
}
