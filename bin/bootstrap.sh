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

# sync_repo <dir> <url> <branch> <label>: echo the action; return 1 on failure.
# Bash disables `set -e` inside $(...), so every git call is checked explicitly.
sync_repo() {
  local dir="$1" url="$2" branch="$3" label="$4"
  if [[ ! -d "$dir/.git" ]]; then
    if git clone -q --branch "$branch" -- "$url" "$dir" >&2; then echo cloned; return 0; fi
    echo "failed: $label (clone of $url failed)" >&2; echo failed; return 1
  fi
  local cur; cur="$(git -C "$dir" branch --show-current)"
  if [[ -n "$(git -C "$dir" status --porcelain)" ]]; then
    echo "skip: $label (dirty)" >&2; echo skipped; return 0
  fi
  if [[ "$cur" != "$branch" ]]; then
    echo "skip: $label (on ${cur:-detached HEAD})" >&2; echo skipped; return 0
  fi
  local before; before="$(git -C "$dir" rev-parse HEAD)"
  if ! git -C "$dir" pull -q --ff-only >&2; then
    echo "failed: $label (cannot fast-forward; local and remote have diverged)" >&2; echo failed; return 1
  fi
  [[ "$before" == "$(git -C "$dir" rev-parse HEAD)" ]] && echo up-to-date || echo updated
}

ws_ref="$REF"
[[ -n "$ws_ref" ]] || ws_ref="$(git ls-remote --symref -- "$URL" HEAD 2>/dev/null | awk '/^ref:/ {sub("refs/heads/","",$2); print $2}')"
if [[ -z "$ws_ref" ]]; then
  echo "cannot read workspace repository $URL (check the URL and your access)" >&2
  exit 1
fi
ws_action="$(sync_repo "$WS" "$URL" "$ws_ref" "$name")" || { echo "workspace $name could not be cloned or updated" >&2; exit 1; }

REPOS_YAML="$(factory_file "$WS" repos.yaml)"
if ! problems="$(validate_workspace "$WS")"; then
  echo "workspace $name does not satisfy the factory workspace contract:" >&2
  echo "$problems" >&2
  echo "$problems"
  exit 1
fi
factory_version_check "$WS" "$FACTORY" "$STRICT" || exit 1

rows=("$name|$(git -C "$WS" branch --show-current)|$(git -C "$WS" rev-parse --short HEAD)|$ws_action")
n="$(yq '.repos | length' "$REPOS_YAML")"
SINGLE="$(yq '[.repos[] | select(.path == ".")] | length' "$REPOS_YAML")"
# keep the cloned repos out of the workspace's git without touching its files
[[ "$SINGLE" != 0 ]] || mkdir -p "$WS/repos"
if [[ "$SINGLE" == 0 ]] && ! git -C "$WS" check-ignore -q repos/__factory_probe__; then
  printf '/repos/*\n!/repos/README.md\n!/repos/AGENTS.md\n!/repos/CLAUDE.md\n' >> "$(git -C "$WS" rev-parse --absolute-git-dir)/info/exclude"
fi
failures=0
for ((i = 0; i < n; i++)); do
  rname="$(yq ".repos[$i].name" "$REPOS_YAML")"
  rurl="$(yq ".repos[$i].url" "$REPOS_YAML")"
  rbranch="$(yq ".repos[$i].branch" "$REPOS_YAML")"
  if [[ "$(yq ".repos[$i].path // \"\"" "$REPOS_YAML")" == "." ]]; then
    # single-repo product: the workspace is the code repo, already synced above
    git -C "$WS" config core.hooksPath "$FACTORY/githooks"
    rows+=("$rname (workspace)|$(git -C "$WS" branch --show-current)|$(git -C "$WS" rev-parse --short HEAD)|$ws_action")
    continue
  fi
  dir="$WS/repos/$rname"
  action="$(sync_repo "$dir" "$rurl" "$rbranch" "$rname")" || failures=$((failures + 1))
  if [[ -d "$dir/.git" ]]; then
    git -C "$dir" config core.hooksPath "$FACTORY/githooks"
    rows+=("$rname|$(git -C "$dir" branch --show-current)|$(git -C "$dir" rev-parse --short HEAD)|$action")
  else
    rows+=("$rname|-|-|$action")
  fi
done

printf '\n%-32s %-16s %-9s %s\n' REPO BRANCH SHA ACTION
for r in "${rows[@]}"; do
  IFS='|' read -r a b c d <<<"$r"
  printf '%-32s %-16s %-9s %s\n' "$a" "$b" "$c" "$d"
done
echo "factory git hooks are installed in every cloned repo (core.hooksPath)"
if [[ $failures -gt 0 ]]; then
  echo "$failures repo(s) failed; see the messages above" >&2
  exit 1
fi
echo "product tree ready: $WS"
if ! product_enabled "$PRODUCTS" "$name"; then
  echo "the factory leaves $name alone until you run: bin/factory-catalog enable $name"
fi
