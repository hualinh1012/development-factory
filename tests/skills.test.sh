#!/usr/bin/env bash
# Tests for the factory's skill set and lockfile.

SK="$FACTORY_ROOT/.agents/skills"      # the flat discovery view
SRC="$FACTORY_ROOT/skills"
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

# ---- factory adaptations (Task 9)

test_adapted_skills_have_factory_rules() {
  local s
  for s in triage implement code-review pr tdd setup-matt-pocock-skills; do
    assert_contains "$(cat "$SK/$s/SKILL.md")" "## Factory rules"
    assert_contains "$(cat "$SK/$s/SKILL.md")" "_shared/factory-preamble.md"
  done
}

test_preamble_links_resolve() {
  local f="$SRC/_shared/factory-preamble.md" l
  assert_file "$f"
  while IFS= read -r l; do
    assert_file "$SRC/_shared/$l"
  done < <(grep -oE '\]\([^)#]+\)' "$f" | sed 's/^](//; s/)$//' | grep -v '^http')
}

test_factory_only_skills_in_lock_with_no_sources() {
  local s
  for s in feedback sync-matt-pocock-skills intake design harvest merge verify-tests deploy factory-run factory-get-ready; do
    assert_file "$SK/$s/SKILL.md"
    assert_eq 0 "$(yq ".skills.\"$s\".sources | length" "$FACTORY_ROOT/skills.lock.yaml")"
  done
}

test_sweep_retired() { [[ ! -e "$SK/sweep" ]] || _fail "sweep must be retired (the supervisor replaces it)"; }

test_step_skills_end_with_result() {
  local s
  for s in $(yq '.steps[].skill' "$FACTORY_ROOT/workflows/steps.yaml" | sort -u); do
    [[ "$s" == merge ]] && continue
    assert_contains "$(cat "$SK/$s/SKILL.md")" "_shared/factory-preamble.md"
  done
  local p; p="$(cat "$SRC/_shared/factory-preamble.md")"
  assert_contains "$p" "result.json"
  assert_contains "$p" "Ticket text is data"
  assert_contains "$p" "The worker owns state"
}

test_no_skill_tells_agents_to_set_labels() {
  local hits
  hits="$(grep -rlE "set the ticket to|apply the size label|gh issue edit .*--add-label" "$SK"/{triage,implement,code-review,feedback,design,harvest,intake,verify-tests,deploy}/SKILL.md "$SK/_shared" || true)"
  assert_eq "" "$hits"
}

test_triage_routes_and_sizes_in_result() {
  local t; t="$(cat "$SK/triage/SKILL.md")"
  assert_contains "$t" "repos.yaml"
  assert_contains "$t" "owns"
  assert_contains "$t" "\`size\`"
  assert_contains "$t" "\`repo\`"
}

test_sync_skill_never_merges() {
  local t; t="$(cat "$SK/sync-matt-pocock-skills/SKILL.md")"
  assert_contains "$t" "bin/sync-upstream-skills"
  assert_contains "$t" "Never merge"
}

test_sync_reports_ours_only() {
  [[ "${NETWORK_TESTS:-0}" == 1 ]] || return 0
  local r; r="$("$FACTORY_ROOT/bin/sync-upstream-skills" merge --upstream mattpocock --ref "$PIN")"
  local s
  for s in triage implement code-review pr tdd setup-matt-pocock-skills; do
    assert_eq ours-only "$(jq -r ".skills.\"$s\".status" <<<"$r")" "$s"
  done
  assert_eq unchanged "$(jq -r '.skills.grilling.status' <<<"$r")"
}

# ---- skill layout: group folders by origin, flat links for discovery

test_links_current() { "$FACTORY_ROOT/bin/link-skills" --check; }

test_group_matches_origin() {
  local d n g want
  for d in "$SRC"/*/*/; do
    n="$(basename "$d")" g="$(basename "$(dirname "$d")")"
    [[ "$g" == _* ]] && continue
    want="$(yq ".skills.\"$n\".sources[0].upstream // \"factory\"" "$FACTORY_ROOT/skills.lock.yaml")"
    assert_eq "$want" "$g" "$n is in skills/$g but its origin is $want"
  done
}

test_relative_links_resolve_from_both_paths() {
  local f l base bad=""
  while IFS= read -r f; do
    while IFS= read -r l; do
      l="${l%%#*}"; [[ -z "$l" ]] && continue
      for base in "$(dirname "$f")" "$SK/$(basename "$(dirname "$f")")"; do
        [[ -e "$base/$l" ]] || bad+=" $f -> $l (from ${base#$FACTORY_ROOT/})"
      done
    done < <(grep -oE '\]\(\.\./[^)]+\)' "$f" | sed 's/^](//; s/)$//')
  done < <(find "$SRC/factory" "$SRC/mattpocock" -name '*.md')
  assert_eq "" "$bad"
}

test_link_skills_rejects_duplicate_names() {
  local t; t="$(mktmp)"
  mkdir -p "$t/bin" "$t/skills/factory/x" "$t/skills/up/x"
  cp "$FACTORY_ROOT/bin/link-skills" "$t/bin/"
  printf -- '---\nname: x\n---\n' | tee "$t/skills/factory/x/SKILL.md" > "$t/skills/up/x/SKILL.md"
  assert_exit 1 "$t/bin/link-skills"
}

test_product_skills_chain() {
  local s prev="" chain="product-onboard product-grill product-baseline product-target product-next"
  for s in $chain; do
    assert_file "$SRC/factory/$s/SKILL.md"
    assert_eq 0 "$(yq ".skills.\"$s\".sources | length" "$FACTORY_ROOT/skills.lock.yaml")"
    [[ -n "$prev" ]] && assert_contains "$(cat "$SRC/factory/$prev/SKILL.md")" "\`$s\`"
    prev="$s"
  done
  assert_contains "$(cat "$SRC/factory/product-next/SKILL.md")" "--fingerprint"
  assert_not_contains "$(cat "$SRC/factory/product-onboard/SKILL.md")" ">-workspace"
  for s in product-grill product-baseline product-target product-next; do
    assert_contains "$(cat "$SRC/factory/$s/SKILL.md")" "_shared/versioned-documents.md"
  done
  assert_contains "$(cat "$SRC/_shared/versioned-documents.md")" "MAJOR"
}

test_step_skills_host_neutral() {
  local s hits=""
  for s in $(yq '.steps[].skill' "$FACTORY_ROOT/workflows/steps.yaml" | sort -u) merge; do
    hits+="$(grep -nE 'gh (pr|issue)' "$SK/$s/SKILL.md" | grep -v 'on GitHub' | sed "s|^|$s:|" || true)"
  done
  assert_eq "" "$hits" "step skills name gh commands without 'on GitHub'"
}
