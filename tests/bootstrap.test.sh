#!/usr/bin/env bash
# Tests for bin/bootstrap.sh and bin/lib/contract.sh.

B="$FACTORY_ROOT/bin/bootstrap.sh"

# Creates bare remotes: $T/remotes/{ws,api,web}.git; workspace lists api + web.
_remotes() {
  T="$(mktmp)"
  mkdir -p "$T/remotes" "$T/src"
  local r
  for r in api web; do
    make_repo "$T/src/$r"
    git clone -q --bare "$T/src/$r" "$T/remotes/$r.git"
  done
  make_workspace "$T/src/ws" "[{\"name\":\"api\",\"url\":\"file://$T/remotes/api.git\",\"branch\":\"main\"},{\"name\":\"web\",\"url\":\"file://$T/remotes/web.git\",\"branch\":\"main\"}]"
  git clone -q --bare "$T/src/ws" "$T/remotes/ws.git"
  PD="$T/products"
  WSD="$PD/ws"
}

_boot() { "$B" "file://$T/remotes/ws.git" --products-dir "$PD" "$@"; }

test_fresh_bootstrap_clones_all() {
  _remotes
  local out; out="$(_boot 2>&1)"
  assert_file "$WSD/repos/api/.git"
  assert_file "$WSD/repos/web/README.md"
  assert_eq "$FACTORY_ROOT/githooks" "$(git -C "$WSD/repos/api" config core.hooksPath)"
  assert_contains "$out" "cloned"
}

test_rerun_is_idempotent() {
  _remotes
  _boot >/dev/null 2>&1
  local out; out="$(_boot 2>&1)"
  assert_contains "$out" "up-to-date"
}

test_rerun_pulls_new_commits() {
  _remotes
  _boot >/dev/null 2>&1
  echo more > "$T/src/api/more.txt"; commit_all "$T/src/api" more
  git -C "$T/src/api" push -q "$T/remotes/api.git" main
  local out; out="$(_boot 2>&1)"
  assert_file "$WSD/repos/api/more.txt"
  assert_contains "$out" "updated"
}

test_dirty_repo_untouched() {
  _remotes
  _boot >/dev/null 2>&1
  local before; before="$(git -C "$WSD/repos/api" rev-parse HEAD)"
  echo wip > "$WSD/repos/api/wip.txt"
  local out; out="$(_boot 2>&1)"
  assert_contains "$out" "skip: api (dirty)"
  assert_file "$WSD/repos/api/wip.txt"
  assert_eq "$before" "$(git -C "$WSD/repos/api" rev-parse HEAD)"
}

test_other_branch_untouched() {
  _remotes
  _boot >/dev/null 2>&1
  git -C "$WSD/repos/web" switch -q -c feat
  local out; out="$(_boot 2>&1)"
  assert_contains "$out" "skip: web (on feat)"
  assert_eq "feat" "$(git -C "$WSD/repos/web" branch --show-current)"
}

test_missing_contract_file_fails() {
  _remotes
  git -C "$T/src/ws" rm -q .factory/labels.md; commit_all "$T/src/ws" rm
  git -C "$T/src/ws" push -q "$T/remotes/ws.git" main
  local out rc=0; out="$(_boot 2>&1)" || rc=$?
  assert_eq 1 "$rc"
  assert_contains "$out" "missing: .factory/labels.md"
}

test_override_paths_honoured() {
  local d; d="$(mktmp)/ws"
  make_workspace "$d" '[{"name":"a","url":"file:///x","branch":"main"}]'
  mkdir -p "$d/docs" && mv "$d/.factory/labels.md" "$d/docs/labels.md"
  yq -i '.agents.labels = "docs/labels.md"' "$d/.factory/repos.yaml"
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  assert_exit 0 validate_workspace "$d"
}

test_invalid_repos_yaml_reported() {
  local d; d="$(mktmp)/ws"
  make_workspace "$d" '[{"name":"a","url":"file:///x","branch":"main"},{"name":"a","url":"file:///y"}]'
  yq -i '.contract_version = 9' "$d/.factory/repos.yaml"
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  local out rc=0; out="$(validate_workspace "$d" 2>&1)" || rc=$?
  assert_eq 1 "$rc"
  assert_contains "$out" "invalid: contract_version"
  assert_contains "$out" "invalid: duplicate repo name a"
  assert_contains "$out" "invalid: repos[1] missing branch"
}

test_strict_version_mismatch_fails() {
  _remotes
  yq -i '.factory_version = "v9.9.9"' "$T/src/ws/.factory/repos.yaml"; commit_all "$T/src/ws" pin
  git -C "$T/src/ws" push -q "$T/remotes/ws.git" main
  local out rc=0; out="$(_boot 2>&1)" || rc=$?
  assert_eq 0 "$rc"
  assert_contains "$out" "warn: workspace pins v9.9.9"
  rc=0; _boot --strict >/dev/null 2>&1 || rc=$?
  assert_eq 1 "$rc"
}
