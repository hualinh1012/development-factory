#!/usr/bin/env bash
# Tests for bin/sync-upstream-skills (lockfile + 3-way merge).

SY="$FACTORY_ROOT/bin/sync-upstream-skills"

_lines() { local i; for i in 1 2 3 4 5 6 7 8 9 10; do echo "line $i"; done; }

# Upstream fixture: C1 = alpha + beta; C2 = alpha line1 changed, beta/NOTES.md added, gamma added.
_upstream() {
  T="$(mktmp)"
  U="$T/upstream"
  mkdir -p "$U/skills/eng/alpha" "$U/skills/eng/beta"
  git -C "$T" init -q -b main upstream 2>/dev/null || true
  { echo "---"; echo "name: alpha"; echo "---"; _lines; } > "$U/skills/eng/alpha/SKILL.md"
  { echo "---"; echo "name: beta"; echo "---"; _lines; } > "$U/skills/eng/beta/SKILL.md"
  commit_all "$U" c1; C1="$(git -C "$U" rev-parse HEAD)"
  sed -i '' 's/^line 1$/line 1 upstream/' "$U/skills/eng/alpha/SKILL.md"
  echo notes > "$U/skills/eng/beta/NOTES.md"
  mkdir -p "$U/skills/eng/gamma"; printf -- '---\nname: gamma\n---\n' > "$U/skills/eng/gamma/SKILL.md"
  commit_all "$U" c2; C2="$(git -C "$U" rev-parse HEAD)"
  R="$T/factory"
  mkdir -p "$R/.agents/skills"
  printf 'upstreams:\n  up:\n    repo: https://example.invalid/up.git\nskills: {}\n' > "$R/skills.lock.yaml"
  export SKILLSYNC_REPO_UP="$U"
}

_sy() { "$SY" --root "$R" "$@"; }
_import() { _sy import --upstream up --ref "$2" --path "skills/eng/$1" --as "$1" >/dev/null; }
_status() { jq -r ".skills.$1.status" <<<"$2"; }
_lockc() { yq ".skills.$1.sources[0].commit" "$R/skills.lock.yaml"; }

test_import_creates_lock_entry() {
  _upstream; _import alpha "$C1"
  assert_file "$R/.agents/skills/alpha/SKILL.md"
  assert_eq "$C1" "$(_lockc alpha)"
  assert_eq "skills/eng/alpha" "$(yq '.skills.alpha.sources[0].path' "$R/skills.lock.yaml")"
}

test_unchanged_at_same_ref() {
  _upstream; _import alpha "$C1"
  assert_eq unchanged "$(_status alpha "$(_sy merge --ref "$C1")")"
}

test_upstream_only_applied() {
  _upstream; _import alpha "$C1"
  local r; r="$(_sy merge --ref "$C2" --apply)"
  assert_eq upstream-only "$(_status alpha "$r")"
  assert_eq "line 1 upstream" "$(sed -n 4p "$R/.agents/skills/alpha/SKILL.md")"
  assert_eq "$C2" "$(_lockc alpha)"
}

test_dry_run_changes_nothing() {
  _upstream; _import alpha "$C1"
  _sy merge --ref "$C2" >/dev/null
  assert_eq "line 1" "$(sed -n 4p "$R/.agents/skills/alpha/SKILL.md")"
  assert_eq "$C1" "$(_lockc alpha)"
}

test_ours_only_kept() {
  _upstream; _import alpha "$C1"
  sed -i '' 's/^line 8$/line 8 ours/' "$R/.agents/skills/alpha/SKILL.md"
  assert_eq ours-only "$(_status alpha "$(_sy merge --ref "$C1")")"
}

test_clean_merge() {
  _upstream; _import alpha "$C1"
  sed -i '' 's/^line 8$/line 8 ours/' "$R/.agents/skills/alpha/SKILL.md"
  local r; r="$(_sy merge --ref "$C2" --apply)"
  assert_eq merged-clean "$(_status alpha "$r")"
  local f; f="$(cat "$R/.agents/skills/alpha/SKILL.md")"
  assert_contains "$f" "line 1 upstream"
  assert_contains "$f" "line 8 ours"
  assert_eq "$C2" "$(_lockc alpha)"
}

test_conflict_not_bumped() {
  _upstream; _import alpha "$C1"
  sed -i '' 's/^line 1$/line 1 ours/' "$R/.agents/skills/alpha/SKILL.md"
  local r; r="$(_sy merge --ref "$C2" --apply)"
  assert_eq conflict "$(_status alpha "$r")"
  assert_contains "$(cat "$R/.agents/skills/alpha/SKILL.md")" "<<<<<<<"
  assert_eq "$C1" "$(_lockc alpha)"
}

test_added_upstream_file() {
  _upstream; _import beta "$C1"
  local r; r="$(_sy merge --ref "$C2" --apply)"
  assert_eq added-upstream "$(jq -r '.skills.beta.files["NOTES.md"]' <<<"$r")"
  assert_file "$R/.agents/skills/beta/NOTES.md"
}

test_removed_upstream_file_kept() {
  _upstream; _import beta "$C1"
  git -C "$U" rm -q skills/eng/beta/SKILL.md; commit_all "$U" rm
  local r; r="$(_sy merge --apply)"
  assert_eq removed-upstream "$(jq -r '.skills.beta.files["SKILL.md"]' <<<"$r")"
  assert_file "$R/.agents/skills/beta/SKILL.md"
}

test_missing_upstream_reported() {
  _upstream; _import beta "$C1"
  git -C "$U" rm -q -r skills/eng/beta; commit_all "$U" rm
  local r; r="$(_sy merge --apply)"
  assert_eq missing-upstream "$(_status beta "$r")"
  assert_eq "$C1" "$(_lockc beta)"
}

test_missing_local_reported() {
  _upstream; _import alpha "$C1"
  rm -r "$R/.agents/skills/alpha"
  local r; r="$(_sy merge --ref "$C2" --apply)"
  assert_eq missing-local "$(_status alpha "$r")"
  [[ ! -e "$R/.agents/skills/alpha" ]] || _fail "alpha was re-created"
}

test_new_lists_gamma() {
  _upstream; _import alpha "$C1"; _import beta "$C1"
  local r; r="$(_sy new --ref "$C2")"
  assert_eq '["skills/eng/gamma"]' "$(jq -c '.new' <<<"$r")"
}

test_factory_only_skipped() {
  _upstream; _import alpha "$C1"
  mkdir -p "$R/.agents/skills/mine"; echo x > "$R/.agents/skills/mine/SKILL.md"
  yq -i '.skills.mine.sources = []' "$R/skills.lock.yaml"
  local r; r="$(_sy merge --ref "$C1")"
  assert_eq null "$(jq -r '.skills.mine' <<<"$r")"
}

test_selected_skill_only() {
  _upstream; _import alpha "$C1"; _import beta "$C1"
  local r; r="$(_sy merge --ref "$C2" --skill beta)"
  assert_eq null "$(jq -r '.skills.alpha' <<<"$r")"
  assert_eq upstream-only "$(_status beta "$r")"
}
