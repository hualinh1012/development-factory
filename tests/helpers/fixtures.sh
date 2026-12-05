#!/usr/bin/env bash
# Fixture builders. No network: every repo is local.

_git() { git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main "$@"; }

# make_repo <dir> [branch]: init a repo with one commit.
make_repo() {
  local dir="$1" branch="${2:-main}"
  mkdir -p "$dir"
  _git -C "$dir" init -q -b "$branch"
  echo "# $(basename "$dir")" > "$dir/README.md"
  _git -C "$dir" add -A
  _git -C "$dir" commit -q -m init
}

# commit_all <dir> <msg>
commit_all() {
  _git -C "$1" add -A
  _git -C "$1" commit -q -m "$2"
}

# make_bare_from <src_dir> <bare_dir>: bare clone; sets src origin to it.
make_bare_from() {
  git clone -q --bare "$1" "$2"
  git -C "$1" remote remove origin 2>/dev/null || true
  git -C "$1" remote add origin "$2"
  git -C "$1" fetch -q origin
  git -C "$1" remote set-head origin main >/dev/null 2>&1 || true
}

# enable_product <ws_dir> [true|false]: set the product's flag in the catalog beside it (<products>/catalog.yaml).
enable_product() {
  local ws="${1%/}" on="${2:-true}" cat
  cat="$(dirname "$ws")/catalog.yaml"
  [[ -f "$cat" ]] || printf 'catalog_version: 1\nproducts: {}\n' > "$cat"
  P="$(basename "$ws")" V="$on" yq -i '.products[strenv(P)].enabled = (strenv(V) == "true")' "$cat"
}

# make_workspace <dir> <repos_json>: contract-compliant workspace (a git repo). Under a folder
# named products/, it is also enabled in that folder's catalog, as onboarding leaves it.
make_workspace() {
  local dir="$1" repos_json="$2"
  mkdir -p "$dir/.factory" "$dir/repos"
  printf '# Workspace\n' > "$dir/.factory/AGENTS.md"
  printf '# Issue tracker\n' > "$dir/.factory/issue-tracker.md"
  printf '# Labels\n' > "$dir/.factory/labels.md"
  printf '/repos/*\n' > "$dir/.gitignore"
  jq -n --argjson repos "$repos_json" '{
      contract_version: 1,
      factory_version: "v0.1.0",
      product: "sample",
      repos: $repos
    }' | yq -P '.' > "$dir/.factory/repos.yaml"
  if [[ ! -d "$dir/.git" ]]; then
    _git -C "$dir" init -q -b main
    commit_all "$dir" init
  fi
  if [[ "$(basename "$(dirname "$dir")")" == products ]]; then enable_product "$dir"; fi
}

# make_v2_workspace <dir> <repos_json> [policy_yaml]: contract v2 workspace with a local tracker.
make_v2_workspace() {
  local dir="$1" repos_json="$2" policy="${3:-}"
  make_workspace "$dir" "$repos_json"
  cp "$FACTORY_ROOT/templates/workspace-skeleton/.factory/labels.md" "$dir/.factory/labels.md"
  yq -i '.contract_version = 2 | .tracker = {"type": "local", "path": "tickets"}' "$dir/.factory/repos.yaml"
  printf '%s\n' "${policy:-policy_version: 1}" > "$dir/.factory/factory-policy.yaml"
  printf '/repos/*\n/tickets/\n' > "$dir/.gitignore"
  commit_all "$dir" v2
}

# fake_agent <bin_dir>: a `claude` that writes $FAKE_RESULT (JSON) as result.json, or nothing.
fake_agent() {
  mkdir -p "$1"
  cat > "$1/claude" <<'SH'
#!/usr/bin/env bash
if [[ "${1:-} ${2:-}" == "auth status" ]]; then
  printf '{"loggedIn": %s, "authMethod": "claude.ai"}\n' "${FAKE_LOGGED_IN:-true}"; exit 0
fi
printf '%s\n' "$@" > "${FAKE_ARGV:-/dev/null}"
env > "${FAKE_ENV:-/dev/null}"
[[ -n "${FAKE_RESULT:-}" ]] && printf '%s' "$FAKE_RESULT" > "$FACTORY_RESULT_DIR/result.json"
exit "${FAKE_EXIT:-0}"
SH
  chmod +x "$1/claude"
}
