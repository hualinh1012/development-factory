#!/usr/bin/env bash
# Tests for the factory's skill set and lockfile.

SK="$FACTORY_ROOT/.agents/skills"
PIN=6f7f7831a625f040a8e06a0e7954826b87ce775a

test_every_skill_has_frontmatter() {
  local d n
  for d in "$SK"/*/; do
    n="$(basename "$d")"
    [[ "$n" == _* ]] && continue
    assert_file "$d/SKILL.md"
    assert_eq "---" "$(head -1 "$d/SKILL.md")" "$n: no frontmatter"
    assert_eq "$n" "$(sed -n '2,/^---$/p' "$d/SKILL.md" | sed -n 's/^name: *//p' | tr -d '"')" "$n: name mismatch"
  done
}

test_lock_matches_dirs() {
  local dirs lock
  dirs="$(cd "$SK" && ls -d */ | tr -d / | grep -v '^_' | sort | tr '\n' ' ')"
  lock="$(yq '.skills | keys | .[]' "$FACTORY_ROOT/skills.lock.yaml" | sort | tr '\n' ' ')"
  assert_eq "$dirs" "$lock"
}

test_adopted_set() {
  local s
  for s in code-review codebase-design diagnosing-bugs domain-modeling grill-with-docs implement implement-spec \
           improve-codebase-architecture pr prototype research retro setup-matt-pocock-skills tdd to-spec to-tickets \
           triage wayfinder grill-me grilling handoff teach to-questionnaire wait-what writing-for-agents; do
    assert_eq "$PIN" "$(yq ".skills.\"$s\".sources[0].commit" "$FACTORY_ROOT/skills.lock.yaml")" "$s not pinned"
  done
  [[ ! -e "$SK/ask-matt" && ! -e "$SK/wizard" ]] || _fail "ask-matt/wizard must not be adopted"
}

test_claude_symlink() { assert_eq "../.agents/skills" "$(readlink "$FACTORY_ROOT/.claude/skills")"; }
test_license_present() { assert_file "$FACTORY_ROOT/THIRD_PARTY_LICENSES/mattpocock-skills.LICENSE"; }

test_sync_clean_at_pin() {
  [[ "${NETWORK_TESTS:-0}" == 1 ]] || return 0
  local r; r="$("$FACTORY_ROOT/bin/sync-upstream-skills" merge --upstream mattpocock --ref "$PIN")"
  local bad; bad="$(jq -r '.skills | to_entries[] | select(.value.status != "unchanged" and .value.status != "ours-only") | .key' <<<"$r")"
  assert_eq "" "$bad" "unexpected sync status: $bad"
}
