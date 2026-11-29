#!/usr/bin/env bash
# Workspace contract checks (v1 and v2). Source this file; functions print problems and return 0/1.
# v1 is enough for the launcher; the pull pipeline (step worker, supervisor, dashboard) needs v2.

SUPPORTED_CONTRACT_VERSIONS="1 2"
# ${BASH_SOURCE[0]} in bash; $0 is the sourced file in zsh
FACTORY_STEPS_YAML="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)/workflows/steps.yaml"

# contract_path <ws_dir> <key: issue_tracker|labels>: echo the configured relative path.
contract_path() {
  local ws="$1" key="$2" def
  case "$key" in
    issue_tracker) def="docs/agents/issue-tracker.md" ;;
    labels) def="docs/agents/triage-labels.md" ;;
  esac
  local v; v="$(yq ".agents.$key // \"\"" "$ws/repos.yaml" 2>/dev/null)"
  echo "${v:-$def}"
}

# validate_workspace <ws_dir>: exit 0 when the workspace satisfies contract v1.
validate_workspace() {
  local ws="$1" problems=()
  if [[ ! -f "$ws/repos.yaml" ]]; then
    echo "missing: repos.yaml"
    return 1
  fi
  if ! yq '.' "$ws/repos.yaml" >/dev/null 2>&1; then
    echo "invalid: repos.yaml does not parse"
    return 1
  fi
  local f
  for f in AGENTS.md CLAUDE.md "$(contract_path "$ws" issue_tracker)" "$(contract_path "$ws" labels)"; do
    [[ -f "$ws/$f" ]] || problems+=("missing: $f")
  done
  local cv; cv="$(yq '.contract_version // ""' "$ws/repos.yaml")"
  [[ " $SUPPORTED_CONTRACT_VERSIONS " == *" $cv "* ]] || problems+=("invalid: contract_version is '$cv', expected one of: $SUPPORTED_CONTRACT_VERSIONS")
  if [[ "$cv" == 2 ]]; then
    local p; while IFS= read -r p; do [[ -n "$p" ]] && problems+=("$p"); done < <(validate_v2 "$ws")
  fi
  [[ -n "$(yq '.factory_version // ""' "$ws/repos.yaml")" ]] || problems+=("invalid: factory_version is empty")
  [[ -n "$(yq '.product // ""' "$ws/repos.yaml")" ]] || problems+=("invalid: product is empty")
  local n i field
  n="$(yq '.repos | length' "$ws/repos.yaml")"
  [[ "$n" -gt 0 ]] 2>/dev/null || problems+=("invalid: repos is empty")
  for ((i = 0; i < ${n:-0}; i++)); do
    for field in name url branch; do
      [[ -n "$(yq ".repos[$i].$field // \"\"" "$ws/repos.yaml")" ]] || problems+=("invalid: repos[$i] missing $field")
    done
    if [[ "$(yq ".repos[$i] | has(\"release_branch\")" "$ws/repos.yaml")" == true ]]; then
      local rb; rb="$(yq ".repos[$i].release_branch // \"\"" "$ws/repos.yaml")"
      if [[ -z "$rb" ]]; then
        problems+=("invalid: repos[$i].release_branch is empty")
      elif [[ "$rb" == "$(yq ".repos[$i].branch // \"\"" "$ws/repos.yaml")" ]]; then
        problems+=("invalid: repos[$i].release_branch must differ from branch")
      fi
    fi
  done
  local rn
  while IFS= read -r rn; do
    [[ -z "$rn" || "$rn" == null ]] && continue
    [[ "$rn" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || problems+=("invalid: repo name $rn (letters, digits, . _ - only)")
  done < <(yq '.repos[].name' "$ws/repos.yaml")
  local single; single="$(yq '[.repos[] | select(.path == ".")] | length' "$ws/repos.yaml")"
  if [[ "$single" -gt 0 && "$n" -ne 1 ]]; then
    problems+=("invalid: a repo with path '.' (single-repo product) must be the only repo")
  fi
  local badpath; badpath="$(yq '[.repos[] | select(has("path") and .path != ".")] | length' "$ws/repos.yaml")"
  [[ "$badpath" == 0 ]] || problems+=("invalid: repos[].path may only be '.' (the workspace itself)")
  if [[ "$single" == 0 ]] && git -C "$ws" rev-parse --git-dir >/dev/null 2>&1 && ! git -C "$ws" check-ignore -q "repos/__factory_probe__"; then
    problems+=("invalid: repos/ is not gitignored (add /repos/* to .gitignore, keeping README.md, AGENTS.md, CLAUDE.md)")
  fi
  local dup
  while IFS= read -r dup; do
    [[ -n "$dup" ]] && problems+=("invalid: duplicate repo name $dup")
  done < <(yq '.repos[].name' "$ws/repos.yaml" | sort | uniq -d)
  if [[ ${#problems[@]} -gt 0 ]]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
}

# validate_v2 <ws_dir>: print v2-only problems (tracker, deploy, all statuses mapped, policy ownership).
validate_v2() {
  local ws="$1" t
  t="$(yq '.tracker.type // ""' "$ws/repos.yaml")"
  case "$t" in
    github) [[ -n "$(yq '.tracker.repo // ""' "$ws/repos.yaml")" ]] || echo "invalid: tracker.repo is required for a github tracker" ;;
    local) ;;
    "") echo "invalid: tracker.type is required (github or local)" ;;
    *) echo "invalid: tracker.type '$t' is not supported (github, local)" ;;
  esac
  local labels="$ws/$(contract_path "$ws" labels)" st bt=$'\x60'
  if [[ ! -f "$FACTORY_STEPS_YAML" ]]; then
    echo "invalid: cannot read the factory's workflows/steps.yaml to check the labels doc"
  elif [[ -f "$labels" ]]; then
    while IFS= read -r st; do
      [[ "$st" == none ]] && continue
      grep -qE "^\|[[:space:]]*${bt}${st}${bt}[[:space:]]*\|" "$labels" || echo "invalid: labels doc does not map status $st"
    done < <(yq '.statuses | keys | .[]' "$FACTORY_STEPS_YAML")
  fi
  if [[ ! -f "$ws/factory-policy.yaml" ]]; then
    echo "missing: factory-policy.yaml"
  else
    yq '.' "$ws/factory-policy.yaml" >/dev/null 2>&1 || echo "invalid: factory-policy.yaml does not parse"
    [[ "$(yq '.policy_version // ""' "$ws/factory-policy.yaml" 2>/dev/null)" == 1 ]] || echo "invalid: factory-policy.yaml policy_version must be 1"
    local co owned=0
    for co in CODEOWNERS .github/CODEOWNERS docs/CODEOWNERS; do
      [[ -f "$ws/$co" ]] && grep -qE '^[[:space:]]*/?factory-policy\.yaml[[:space:]]+@' "$ws/$co" && owned=1
    done
    [[ $owned == 1 ]] || echo "invalid: CODEOWNERS must name the factory maintainer for factory-policy.yaml"
  fi
  return 0
}

# factory_version_check <ws_dir> <factory_dir> <strict:0|1>
factory_version_check() {
  local ws="$1" factory="$2" strict="$3" pin cur
  pin="$(yq '.factory_version' "$ws/repos.yaml")"
  cur="$(git -C "$factory" describe --tags --exact-match 2>/dev/null || echo "untagged $(git -C "$factory" rev-parse --short HEAD)")"
  if [[ "$pin" != "$cur" ]]; then
    echo "warn: workspace pins $pin, factory is at $cur"
    [[ "$strict" == 1 ]] && return 1
  fi
  return 0
}
