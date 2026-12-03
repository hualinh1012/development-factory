#!/usr/bin/env bash
# Workspace contract checks (v1 and v2). Source this file; functions print problems and return 0/1.
# v1 is enough for the launcher; the pull pipeline (step worker, supervisor, dashboard) needs v2.

SUPPORTED_CONTRACT_VERSIONS="1 2"
# ${BASH_SOURCE[0]} in bash; $0 is the sourced file in zsh
FACTORY_STEPS_YAML="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)/workflows/steps.yaml"

# factory_file <ws_dir> <name>: where a workspace's factory file lives. Bash's one lookup
# (python: guards/lib/common.py). A product without .factory/ is not onboarded.
factory_file() { echo "${1%/}/.factory/$2"; }

# product_enabled <products_dir> <product>: exit 0 when products/catalog.yaml enables the product.
# Opt-in: no catalog, no entry or `enabled: false` means the factory leaves it alone
# (python: bin/lib/factory/catalog.py; change it with bin/factory-catalog).
product_enabled() {
  local cat="${1%/}/catalog.yaml"
  [[ -f "$cat" ]] || return 1
  [[ "$(P="$2" yq '.products[strenv(P)].enabled == true' "$cat" 2>/dev/null)" == true ]]
}

# contract_path <ws_dir> <key: issue_tracker|labels>: echo the path relative to the workspace root.
contract_path() {
  local ws="$1" key="$2" def
  case "$key" in
    issue_tracker) def=".factory/issue-tracker.md" ;;
    labels) def=".factory/labels.md" ;;
  esac
  local v; v="$(yq ".agents.$key // \"\"" "$(factory_file "$ws" repos.yaml)" 2>/dev/null)"
  echo "${v:-$def}"
}

# validate_workspace <ws_dir>: exit 0 when the workspace satisfies contract v1.
validate_workspace() {
  local ws="$1" problems=()
  local ry; ry="$(factory_file "$ws" repos.yaml)"
  if [[ ! -f "$ry" ]]; then
    echo "not onboarded: no .factory/repos.yaml (use the product-onboard skill)"
    return 1
  fi
  if ! yq '.' "$ry" >/dev/null 2>&1; then
    echo "invalid: repos.yaml does not parse"
    return 1
  fi
  local f
  for f in .factory/AGENTS.md "$(contract_path "$ws" issue_tracker)" "$(contract_path "$ws" labels)"; do
    [[ -f "$ws/$f" ]] || problems+=("missing: $f")
  done
  local cv; cv="$(yq '.contract_version // ""' "$ry")"
  [[ " $SUPPORTED_CONTRACT_VERSIONS " == *" $cv "* ]] || problems+=("invalid: contract_version is '$cv', expected one of: $SUPPORTED_CONTRACT_VERSIONS")
  if [[ "$cv" == 2 ]]; then
    local p; while IFS= read -r p; do [[ -n "$p" ]] && problems+=("$p"); done < <(validate_v2 "$ws")
  fi
  [[ -n "$(yq '.factory_version // ""' "$ry")" ]] || problems+=("invalid: factory_version is empty")
  [[ -n "$(yq '.product // ""' "$ry")" ]] || problems+=("invalid: product is empty")
  local n i field
  n="$(yq '.repos | length' "$ry")"
  [[ "$n" -gt 0 ]] 2>/dev/null || problems+=("invalid: repos is empty")
  for ((i = 0; i < ${n:-0}; i++)); do
    for field in name url branch; do
      [[ -n "$(yq ".repos[$i].$field // \"\"" "$ry")" ]] || problems+=("invalid: repos[$i] missing $field")
    done
    local pr_ready host
    pr_ready="$(yq ".repos[$i].pr.ready // \"\"" "$ry")"
    [[ -z "$pr_ready" || "$pr_ready" == factory || "$pr_ready" == person ]] || problems+=("invalid: repos[$i].pr.ready '$pr_ready' is not factory|person")
    local sb; sb="$(yq ".repos[$i].subtask_branch // \"\"" "$ry")"
    [[ -z "$sb" || "$sb" == parent ]] || problems+=("invalid: repos[$i].subtask_branch '$sb' is not parent")
    host="$(yq ".repos[$i].host // \"\"" "$ry")"
    [[ -z "$host" || "$host" == github || "$host" == gitlab ]] || problems+=("invalid: repos[$i].host '$host' is not github|gitlab")
    if [[ "$(yq ".repos[$i] | has(\"release_branch\")" "$ry")" == true ]]; then
      local rb; rb="$(yq ".repos[$i].release_branch // \"\"" "$ry")"
      if [[ -z "$rb" ]]; then
        problems+=("invalid: repos[$i].release_branch is empty")
      elif [[ "$rb" == "$(yq ".repos[$i].branch // \"\"" "$ry")" ]]; then
        problems+=("invalid: repos[$i].release_branch must differ from branch")
      fi
    fi
  done
  local rn
  while IFS= read -r rn; do
    [[ -z "$rn" || "$rn" == null ]] && continue
    [[ "$rn" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || problems+=("invalid: repo name $rn (letters, digits, . _ - only)")
  done < <(yq '.repos[].name' "$ry")
  local single; single="$(yq '[.repos[] | select(.path == ".")] | length' "$ry")"
  if [[ "$single" -gt 0 && "$n" -ne 1 ]]; then
    problems+=("invalid: a repo with path '.' (single-repo product) must be the only repo")
  fi
  local badpath; badpath="$(yq '[.repos[] | select(has("path") and .path != ".")] | length' "$ry")"
  [[ "$badpath" == 0 ]] || problems+=("invalid: repos[].path may only be '.' (the workspace itself)")
  local dup
  while IFS= read -r dup; do
    [[ -n "$dup" ]] && problems+=("invalid: duplicate repo name $dup")
  done < <(yq '.repos[].name' "$ry" | sort | uniq -d)
  if [[ ${#problems[@]} -gt 0 ]]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
}

# FACTORY_MAP_SECTIONS: the headings of the product map, .factory/AGENTS.md (workspace skeleton).
FACTORY_MAP_SECTIONS=("Source of truth" "Git flow" "Workflows" "Docs" "Architecture" "Product rules the factory respects" "Not mapped yet")

# map_gaps <ws_dir>: print each map section .factory/AGENTS.md lacks, and each `<TODO …>` placeholder
# left in it; exit 1 when there is any. Advisory (product-onboard runs it); validate_workspace doesn't.
map_gaps() {
  local map s gaps=0
  map="$(factory_file "$1" AGENTS.md)"
  [[ -f "$map" ]] || { echo "missing: .factory/AGENTS.md"; return 1; }
  for s in "${FACTORY_MAP_SECTIONS[@]}"; do
    grep -qxF "## $s" "$map" || { echo "map: no '## $s' section"; gaps=1; }
  done
  if grep -q '<TODO' "$map"; then
    echo "map: $(grep -c '<TODO' "$map") line(s) still hold a <TODO …> placeholder"
    gaps=1
  fi
  return "$gaps"
}

# outside_factory_changes <ws_dir>: print each uncommitted change (git status --porcelain) outside .factory/,
# in the workspace and in each repos/<name> checkout; exit 1 when there is any. product-onboard runs it:
# the factory writes about itself only in .factory/ (contract: "What the factory writes in a product").
outside_factory_changes() {
  local ws="$1" d label line found=0 dirs
  # find, not a repos/* glob: zsh stops on an unmatched glob, and a single-repo product has no repos/.
  dirs=("$ws")
  [[ -d "$ws/repos" ]] && while IFS= read -r d; do dirs+=("$d"); done \
    < <(find "$ws/repos" -mindepth 1 -maxdepth 1 -type d | sort)
  for d in "${dirs[@]}"; do
    git -C "$d" rev-parse --is-inside-work-tree >/dev/null 2>&1 || continue
    [[ "$d" == "$ws" ]] && label="workspace" || label="repos/${d##*/}"
    while IFS= read -r line; do
      [[ -z "$line" || "${line:3}" == .factory/* ]] && continue
      echo "$label: $line"; found=1
    done < <(git -C "$d" status --porcelain --untracked-files=all)
  done
  return "$found"
}

# validate_v2 <ws_dir>: print v2-only problems (tracker, deploy, all statuses mapped, policy ownership).
validate_v2() {
  local ws="$1" t rv; rv="$(factory_file "$ws" repos.yaml)"
  t="$(yq '.tracker.type // ""' "$rv")"
  case "$t" in
    github) [[ -n "$(yq '.tracker.repo // ""' "$(factory_file "$ws" repos.yaml)")" ]] || echo "invalid: tracker.repo is required for a github tracker" ;;
    jira)
      [[ -n "$(yq '.tracker.site // ""' "$rv")" ]] || echo "invalid: tracker.site is required for a jira tracker"
      [[ -n "$(yq '.tracker.project // ""' "$rv")" ]] || echo "invalid: tracker.project is required for a jira tracker" ;;
    local)
      [[ "$(yq '.tracker | has("intake")' "$rv")" == false ]] || echo "invalid: local tracker supports no intake"
      [[ "$(yq '.tracker | has("board")' "$rv")" == false ]] || echo "invalid: local tracker supports no board" ;;
    "") echo "invalid: tracker.type is required (github, local or jira)" ;;
    *) echo "invalid: tracker.type '$t' is not supported (github, local, jira)" ;;
  esac
  local labels="$ws/$(contract_path "$ws" labels)" st bt=$'\x60'
  if [[ ! -f "$FACTORY_STEPS_YAML" ]]; then
    echo "invalid: cannot read the factory's workflows/steps.yaml to check the labels doc"
  elif [[ -f "$labels" ]]; then
    while IFS= read -r st; do
      [[ "$st" == none ]] && continue
      grep -qE "^\|[[:space:]]*${bt}${st}${bt}[[:space:]]*\|" "$labels" || echo "invalid: labels doc does not map status $st"
    done < <(yq '.statuses | keys | .[]' "$FACTORY_STEPS_YAML")
    if [[ "$t" == local ]] && awk '
      BEGIN { bt = sprintf("%c", 96); row = "^[ \t]*[|][ \t]*" bt "[^" bt "]+" bt "[ \t]*[|][ \t]*" bt "[^" bt "]+" bt "[ \t]*[|]" }
      $0 ~ /^[ \t]*[|][ \t|:-]*$/ { next }
      $0 !~ row && /^[ \t]*[|]/ { n = split($0, c, "|"); h = c[4]; gsub(/[ \t`]/, "", h); mirror = (n >= 4 && tolower(h) == "trackerstatus"); next }
      mirror && $0 ~ (row "[ \t]*[^| \t]") { found = 1 }
      END { exit !found }' "$labels"; then
      echo "invalid: local tracker supports no tracker status column in the labels doc"
    fi
  fi
  local pol; pol="$(factory_file "$ws" factory-policy.yaml)"
  if [[ ! -f "$pol" ]]; then
    echo "missing: .factory/factory-policy.yaml"
  else
    yq '.' "$pol" >/dev/null 2>&1 || echo "invalid: factory-policy.yaml does not parse"
    [[ "$(yq '.policy_version // ""' "$pol" 2>/dev/null)" == 1 ]] || echo "invalid: factory-policy.yaml policy_version must be 1"
  fi
  return 0
}

# factory_version_check <ws_dir> <factory_dir> <strict:0|1>
factory_version_check() {
  local ws="$1" factory="$2" strict="$3" pin cur
  pin="$(yq '.factory_version' "$(factory_file "$ws" repos.yaml)")"
  cur="$(git -C "$factory" describe --tags --exact-match 2>/dev/null || echo "untagged $(git -C "$factory" rev-parse --short HEAD)")"
  if [[ "$pin" != "$cur" ]]; then
    echo "warn: workspace pins $pin, factory is at $cur"
    [[ "$strict" == 1 ]] && return 1
  fi
  return 0
}
