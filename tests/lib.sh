#!/usr/bin/env bash
# Tiny assert library. Each assert prints a reason and returns 1 on failure.

FACTORY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export FACTORY_ROOT
_TMP_DIRS=()

mktmp() {
  local d; d="$(mktemp -d "${TMPDIR:-/tmp}/factory-test.XXXXXX")"
  d="$(cd "$d" && pwd -P)"
  _TMP_DIRS+=("$d")
  echo "$d"
}

cleanup_tmp() {
  local d
  for d in "${_TMP_DIRS[@]+"${_TMP_DIRS[@]}"}"; do rm -rf "$d"; done
  _TMP_DIRS=()
}

_fail() { echo "    assertion failed: $*" >&2; return 1; }

assert_eq() {
  [[ "$1" == "$2" ]] || _fail "${3:-expected [$1] got [$2]}"
}

assert_exit() {
  local want="$1"; shift
  local got=0
  "$@" >/dev/null 2>&1 || got=$?
  [[ "$got" == "$want" ]] || _fail "expected exit $want got $got: $*"
}

assert_contains() {
  [[ "$1" == *"$2"* ]] || _fail "expected to contain [$2] in [$1]"
}

assert_not_contains() {
  [[ "$1" != *"$2"* ]] || _fail "expected NOT to contain [$2]"
}

assert_file() {
  [[ -e "$1" ]] || _fail "missing file $1"
}

# sed_i <script> <file>: in-place sed that works with BSD and GNU sed
sed_i() { sed "$1" "$2" > "$2.sed" && cat "$2.sed" > "$2" && rm "$2.sed"; }
