#!/usr/bin/env bash
# Workspace contract v1 checks. Source this file; functions print problems and return 0/1.

SUPPORTED_CONTRACT_VERSION=1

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
  [[ "$cv" == "$SUPPORTED_CONTRACT_VERSION" ]] || problems+=("invalid: contract_version is '$cv', expected $SUPPORTED_CONTRACT_VERSION")
  [[ -n "$(yq '.factory_version // ""' "$ws/repos.yaml")" ]] || problems+=("invalid: factory_version is empty")
  [[ -n "$(yq '.product // ""' "$ws/repos.yaml")" ]] || problems+=("invalid: product is empty")
  local n i field
  n="$(yq '.repos | length' "$ws/repos.yaml")"
  [[ "$n" -gt 0 ]] 2>/dev/null || problems+=("invalid: repos is empty")
  for ((i = 0; i < ${n:-0}; i++)); do
    for field in name url branch; do
      [[ -n "$(yq ".repos[$i].$field // \"\"" "$ws/repos.yaml")" ]] || problems+=("invalid: repos[$i] missing $field")
    done
  done
  local rn
  while IFS= read -r rn; do
    [[ -z "$rn" || "$rn" == null ]] && continue
    [[ "$rn" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || problems+=("invalid: repo name $rn (letters, digits, . _ - only)")
  done < <(yq '.repos[].name' "$ws/repos.yaml")
  if git -C "$ws" rev-parse --git-dir >/dev/null 2>&1 && ! git -C "$ws" check-ignore -q "repos/__factory_probe__"; then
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
