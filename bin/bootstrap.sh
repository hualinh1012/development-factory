#!/usr/bin/env bash
# bootstrap.sh <workspace-git-url> [--ref <ref>] [--strict] [--products-dir <dir>]
#
# Builds (or updates) a product tree under products/<workspace-name>/:
# clones the workspace, validates the workspace contract, then clones every repo in
# repos.yaml into repos/<name> and installs the factory git hooks there.
# Idempotent. Never touches a repo that is dirty or on a different branch.
set -euo pipefail

FACTORY="$(cd "$(dirname "$0")/.." && pwd)"
source "$FACTORY/bin/lib/contract.sh"

usage() { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

URL="" REF="" STRICT=0 PRODUCTS="$FACTORY/products"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --ref) REF="$2"; shift 2 ;;
    --strict) STRICT=1; shift ;;
    --products-dir) PRODUCTS="$2"; shift 2 ;;
    -h|--help) usage 0 ;;
    -*) echo "unknown option $1" >&2; usage 1 ;;
    *) URL="$1"; shift ;;
  esac
done
[[ -n "$URL" ]] || usage 1

for dep in git yq jq; do
  command -v "$dep" >/dev/null 2>&1 || { echo "missing dependency: $dep (macOS: brew install $dep; Linux: see its install docs)" >&2; exit 1; }
done

name="$(basename "${URL%/}")"; name="${name%.git}"
WS="$PRODUCTS/$name"
mkdir -p "$PRODUCTS"

# sync_repo <dir> <url> <branch> <label>: echo action
sync_repo() {
  local dir="$1" url="$2" branch="$3" label="$4"
  if [[ ! -d "$dir/.git" ]]; then
    git clone -q --branch "$branch" "$url" "$dir"
    echo cloned
    return
  fi
  local cur; cur="$(git -C "$dir" branch --show-current)"
  if [[ -n "$(git -C "$dir" status --porcelain)" ]]; then
    echo "skip: $label (dirty)" >&2; echo skipped; return
  fi
  if [[ "$cur" != "$branch" ]]; then
    echo "skip: $label (on ${cur:-detached HEAD})" >&2; echo skipped; return
  fi
  local before; before="$(git -C "$dir" rev-parse HEAD)"
  git -C "$dir" pull -q --ff-only
  [[ "$before" == "$(git -C "$dir" rev-parse HEAD)" ]] && echo up-to-date || echo updated
}

ws_branch="${REF:-}"
if [[ -z "$ws_branch" ]]; then
  ws_action="$(sync_repo "$WS" "$URL" "$(git ls-remote --symref "$URL" HEAD | awk '/^ref:/ {sub("refs/heads/","",$2); print $2}')" "$name")"
else
  ws_action="$(sync_repo "$WS" "$URL" "$REF" "$name")"
fi

if ! problems="$(validate_workspace "$WS")"; then
  echo "workspace $name does not satisfy the factory workspace contract:" >&2
  echo "$problems" >&2
  echo "$problems"
  exit 1
fi
factory_version_check "$WS" "$FACTORY" "$STRICT" || exit 1

rows=("$name|$(git -C "$WS" branch --show-current)|$(git -C "$WS" rev-parse --short HEAD)|$ws_action")
n="$(yq '.repos | length' "$WS/repos.yaml")"
mkdir -p "$WS/repos"
for ((i = 0; i < n; i++)); do
  rname="$(yq ".repos[$i].name" "$WS/repos.yaml")"
  rurl="$(yq ".repos[$i].url" "$WS/repos.yaml")"
  rbranch="$(yq ".repos[$i].branch" "$WS/repos.yaml")"
  dir="$WS/repos/$rname"
  action="$(sync_repo "$dir" "$rurl" "$rbranch" "$rname")"
  git -C "$dir" config core.hooksPath "$FACTORY/githooks"
  rows+=("$rname|$(git -C "$dir" branch --show-current)|$(git -C "$dir" rev-parse --short HEAD)|$action")
done

printf '\n%-32s %-16s %-9s %s\n' REPO BRANCH SHA ACTION
for r in "${rows[@]}"; do
  IFS='|' read -r a b c d <<<"$r"
  printf '%-32s %-16s %-9s %s\n' "$a" "$b" "$c" "$d"
done
echo "product tree ready: $WS"
