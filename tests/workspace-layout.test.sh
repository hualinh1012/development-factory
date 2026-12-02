#!/usr/bin/env bash
# The .factory/ layout: committed, ignored or missing, for single-repo and multi-repo products.

G="$FACTORY_ROOT/guards"

# _product <multi|single> <committed|ignored>: products/site under $T
_product() {
  T="$(mktmp)"; D="$T/products/site"
  export FACTORY_PRODUCTS_DIR="$T/products" FACTORY_RUNS_DIR="$T/runs" FACTORY_WORK_DIR="$T/work"
  unset FACTORY_SIGNING_KEY FACTORY_DASHBOARD_URL
  if [[ "$1" == single ]]; then
    make_v2_workspace "$D" '[{"name":"site","path":".","url":"file:///x","branch":"main","protected":["infra/**"]}]'
  else
    make_v2_workspace "$D" '[{"name":"api","url":"file:///x","branch":"main","protected":["infra/**"]}]'
    make_repo "$D/repos/api"
  fi
  if [[ "$2" == ignored ]]; then
    printf '/repos/*\n/tickets/\n/.factory/\n' > "$D/.gitignore"
    git -C "$D" rm -rq --cached .factory; commit_all "$D" "ignore the factory"
    assert_eq "" "$(git -C "$D" ls-files .factory)"
  fi
  A=("$FACTORY_ROOT/trackers/local/adapter" --workspace "$D")
}

_works() {  # the contract, a run's checkout and context, and the guards in it
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  assert_eq "" "$(validate_workspace "$D")"
  printf 'x\n' > "$T/b"
  local repo=api; [[ "$1" == single ]] && repo=site
  "${A[@]}" create --title t --body-file "$T/b" --status planned >/dev/null
  local c; c="$("$FACTORY_ROOT/bin/factory-step" claim L4 site)"
  local f; f="$(jq -r .folder <<<"$c")"
  local ctx; ctx="$("$FACTORY_ROOT/bin/factory-run" --context-only --step L4 --ticket 1 --run "$(jq -r .run <<<"$c")" "site/$repo")"
  assert_contains "$ctx" "$D/.factory/repos.yaml"
  assert_contains "$ctx" "$D/.factory/issue-tracker.md"
  assert_exit 2 "$G/check-protected-path" "$f/infra/main.tf"
  FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$D/.factory/factory-policy.yaml"
  [[ "$1" == multi ]] || FACTORY_RUN=1 assert_exit 2 "$G/check-protected-path" "$f/.factory/repos.yaml"
  FACTORY_RUN=1 assert_exit 0 "$G/check-protected-path" "$f/src/a.ts"
  assert_contains "$("$FACTORY_ROOT/bin/factory-dashboard" --once)" '"site"'
}

test_layout_single_committed() { _product single committed; _works single; }
test_layout_single_ignored()   { _product single ignored;   _works single; }
test_layout_multi_committed()  { _product multi committed;  _works multi; }
test_layout_multi_ignored()    { _product multi ignored;    _works multi; }

test_missing_factory_folder_is_not_onboarded() {
  _product single committed
  rm -rf "$D/.factory"
  local before; before="$(cd "$D" && find . -type f -not -path './.git/*' | sort)"
  local cmd out rc
  for cmd in "factory-step L1 site" "factory-step claim L2 site" "factory-supervise site" "factory-run --context-only site"; do
    rc=0; out="$("$FACTORY_ROOT"/bin/$cmd 2>&1)" || rc=$?
    [[ $rc -ne 0 ]] || _fail "$cmd succeeded"
    assert_contains "$out" "not onboarded"
  done
  assert_contains "$(source "$FACTORY_ROOT/bin/lib/contract.sh"; validate_workspace "$D")" "not onboarded"
  assert_not_contains "$("$FACTORY_ROOT/bin/factory-dashboard" --once)" '"site"'
  assert_eq "$before" "$(cd "$D" && find . -type f -not -path './.git/*' | sort)"
}

test_old_layout_is_not_onboarded() {
  _product single committed
  mv "$D/.factory/repos.yaml" "$D/repos.yaml"
  assert_contains "$("$FACTORY_ROOT/bin/factory-step" L1 site 2>&1 || true)" "not onboarded"
}

test_bootstrap_ignores_clones_without_touching_the_product() {
  _product multi committed
  printf '/tickets/\n' > "$D/.gitignore"
  git clone -q --bare "$D/repos/api" "$T/api.git"
  yq -i ".repos[0].url = \"$T/api.git\"" "$D/.factory/repos.yaml"; git -C "$D" add .gitignore .factory; _git -C "$D" commit -q -m x
  git clone -q --bare "$D" "$T/new.git"
  "$FACTORY_ROOT/bin/bootstrap.sh" "$T/new.git" --products-dir "$T/p2" >/dev/null
  assert_file "$T/p2/new/repos/api/README.md"
  assert_eq "" "$(git -C "$T/p2/new" status --porcelain)"
}

test_bootstrap_says_not_onboarded() {
  _product single ignored
  git clone -q --bare "$D" "$T/site.git"
  local rc=0 out; out="$("$FACTORY_ROOT/bin/bootstrap.sh" "$T/site.git" --products-dir "$T/p2" 2>&1)" || rc=$?
  assert_eq 1 "$rc"; assert_contains "$out" "not onboarded"
}
