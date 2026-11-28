#!/usr/bin/env bash
# Tests for factory instruction files, contract doc, workflows and templates.

STATUSES="triage needs-info ready-for-agent ready-for-human in-progress in-review changes-requested approved needs-human wontfix"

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

test_stages_yaml_has_five_stages() {
  assert_eq "triage implement review feedback sweep" "$(yq '.stages | keys | join(" ")' "$FACTORY_ROOT/workflows/stages.yaml")"
}

test_stages_have_required_fields() {
  local s
  for s in triage implement review feedback sweep; do
    assert_eq 60 "$(yq ".stages.$s.timeout_min" "$FACTORY_ROOT/workflows/stages.yaml")"
    [[ "$(yq ".stages.$s.commands | length" "$FACTORY_ROOT/workflows/stages.yaml")" -gt 0 ]] || _fail "$s has no commands"
  done
  assert_eq false "$(yq '.stages.triage.edit' "$FACTORY_ROOT/workflows/stages.yaml")"
  assert_eq workspace "$(yq '.stages.triage.cwd' "$FACTORY_ROOT/workflows/stages.yaml")"
}

test_contract_lists_all_statuses() {
  local c; c="$(cat "$FACTORY_ROOT/contract/workspace-contract.md")"
  local s; for s in $STATUSES; do assert_contains "$c" "\`$s\`"; done
}

test_limits_values() {
  local l; l="$(cat "$FACTORY_ROOT/workflows/limits.md")"
  assert_contains "$l" "| Review → fix cycles per PR | 3 |"
  assert_contains "$l" "| Implement attempts per ticket | 2 |"
  assert_contains "$l" "| CI-fix attempts per push | 2 |"
  assert_contains "$l" "| Agent runtime per stage run | 60 min |"
}

test_required_docs_exist() {
  local f
  for f in rules/definition-of-ready.md rules/eligibility.md rules/pr-checklist.md rules/review-rubric.md \
           workflows/state-machine.md workflows/stages.md templates/ticket.md templates/pr.md templates/adr.md \
           templates/repos.yaml .claude/settings.json; do
    assert_file "$FACTORY_ROOT/$f"
  done
}

test_no_agent_ok_label() {
  if git -C "$FACTORY_ROOT" grep -q "agent-ok" -- rules workflows contract AGENTS.md templates; then _fail "agent-ok still referenced"; fi
}
