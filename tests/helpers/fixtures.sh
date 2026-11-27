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

# make_workspace <dir> <repos_json>: contract-compliant workspace (a git repo).
make_workspace() {
  local dir="$1" repos_json="$2"
  mkdir -p "$dir/docs/agents" "$dir/repos"
  printf '# Workspace\n' > "$dir/AGENTS.md"
  printf '@AGENTS.md\n' > "$dir/CLAUDE.md"
  printf '# Issue tracker\n' > "$dir/docs/agents/issue-tracker.md"
  printf '# Triage labels\n' > "$dir/docs/agents/triage-labels.md"
  printf '/repos/*\n' > "$dir/.gitignore"
  jq -n --argjson repos "$repos_json" '{
      contract_version: 1,
      factory_version: "v0.1.0",
      product: "sample",
      repos: $repos
    }' | yq -P '.' > "$dir/repos.yaml"
  if [[ ! -d "$dir/.git" ]]; then
    _git -C "$dir" init -q -b main
    commit_all "$dir" init
  fi
}
