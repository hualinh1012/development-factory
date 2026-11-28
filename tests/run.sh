#!/usr/bin/env bash
# Runs every test_* function in the given *.test.sh files (default: all).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

for dep in git yq jq python3; do
  command -v "$dep" >/dev/null 2>&1 || { echo "missing dependency: $dep (brew install $dep)"; exit 1; }
done

files=("$@")
[[ ${#files[@]} -eq 0 ]] && files=("$ROOT"/tests/*.test.sh)

pass=0; fail=0
for f in "${files[@]}"; do
  names="$(bash -c "source '$f'; declare -F" | awk '{print $3}' | grep '^test_' || true)"
  for t in $names; do
    if out="$(bash -c "
      set -u
      source '$ROOT/tests/lib.sh'
      source '$ROOT/tests/helpers/fixtures.sh'
      source '$f'
      trap 'rc=\$?; cleanup_tmp; exit \$rc' EXIT
      set -e
      $t
    " 2>&1)"; then
      echo "PASS $(basename "$f") $t"; pass=$((pass+1))
    else
      echo "FAIL $(basename "$f") $t"; echo "$out" | sed 's/^/    /' | tail -20; fail=$((fail+1))
    fi
  done
done
echo "---- $pass passed, $fail failed"
[[ $fail -eq 0 ]]
