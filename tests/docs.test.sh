#!/usr/bin/env bash
# Tests for factory instruction files, contract doc, workflows and templates.

_statuses() { yq '.statuses | keys | .[] | select(. != "none")' "$FACTORY_ROOT/workflows/steps.yaml"; }

test_claude_md_is_shim() { assert_eq "@AGENTS.md" "$(cat "$FACTORY_ROOT/CLAUDE.md")"; }

test_agents_md_short_and_has_precedence() {
  local f="$FACTORY_ROOT/AGENTS.md"
  assert_file "$f"
  [[ "$(wc -l < "$f")" -le 120 ]] || _fail "AGENTS.md longer than 120 lines"
  assert_contains "$(cat "$f")" "factory > workspace > repo"
  assert_contains "$(cat "$f")" "repos.yaml"
}

test_skeleton_passes_contract() {
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  assert_exit 0 validate_workspace "$FACTORY_ROOT/templates/workspace-skeleton"
}

test_steps_yaml_has_ten_steps() {
  assert_eq "L1 L2 L3 L4 L5 L6 L8 L7 L9 L10" "$(yq '.order | join(" ")' "$FACTORY_ROOT/workflows/steps.yaml")"
  assert_eq 32 "$(yq '.statuses | length' "$FACTORY_ROOT/workflows/steps.yaml")"
}

test_steps_have_required_fields() {
  local y="$FACTORY_ROOT/workflows/steps.yaml" s f
  for s in $(yq '.order[]' "$y"); do
    for f in name input working outputs runner skill mode tier timeout_min max_attempts max_parallel token; do
      [[ "$(yq ".steps.$s | has(\"$f\")" "$y")" == true ]] || _fail "$s has no $f"
    done
    assert_eq "$(yq ".steps.$s.input | length" "$y")" "$(yq ".steps.$s.working | length" "$y")" "$s input/working"
    assert_file "$FACTORY_ROOT/.agents/skills/$(yq ".steps.$s.skill" "$y")/SKILL.md"
    for f in $(yq ".steps.$s.input[], .steps.$s.working[], .steps.$s.outputs[]" "$y"); do
      [[ "$(yq ".statuses | has(\"$f\")" "$y")" == true ]] || _fail "$s uses unknown status $f"
    done
  done
  assert_eq human "$(yq '.steps.L8.mode' "$y")"
  assert_eq human "$(yq '.steps.L10.mode' "$y")"
}

test_skeleton_labels_doc_maps_all_statuses() {
  local c; c="$(cat "$FACTORY_ROOT/templates/workspace-skeleton/docs/agents/triage-labels.md")"
  local s; for s in $(_statuses); do assert_contains "$c" "| \`$s\` |"; done
  assert_contains "$(cat "$FACTORY_ROOT/contract/workspace-contract.md")" "factory-policy.yaml"
}

test_limits_values() {
  local l; l="$(cat "$FACTORY_ROOT/workflows/limits.md")"
  assert_contains "$l" "| Review → fix cycles per PR | 3 |"
  assert_contains "$l" "| Implement attempts per ticket | 2 |"
  assert_contains "$l" "| CI-fix attempts per push | 2 |"
  assert_contains "$l" "| Clarification rounds per ticket | 3 |"
  assert_contains "$l" "| Agent runtime per step run | 60 min |"
  assert_eq 3 "$(yq '.limits.review_cycles' "$FACTORY_ROOT/workflows/steps.yaml")"
}

test_required_docs_exist() {
  local f
  for f in rules/definition-of-ready.md rules/eligibility.md rules/pr-checklist.md rules/review-rubric.md \
           workflows/state-machine.md workflows/steps.md workflows/steps.yaml templates/ticket.md templates/pr.md templates/adr.md \
           templates/repos.yaml .claude/settings.json; do
    assert_file "$FACTORY_ROOT/$f"
  done
}

test_no_agent_ok_label() {
  if git -C "$FACTORY_ROOT" grep -q "agent-ok" -- rules workflows contract AGENTS.md templates; then _fail "agent-ok still referenced"; fi
}
