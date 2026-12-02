#!/usr/bin/env bash
# The product catalog (products/catalog.yaml): opt-in, enforced by the scripts, changed by bin/factory-catalog.

FC="$FACTORY_ROOT/bin/factory-catalog"

# _two: products/on (enabled) and products/off (onboarded, not in the catalog) under $T
_two() {
  T="$(mktmp)"
  export FACTORY_PRODUCTS_DIR="$T/products" FACTORY_RUNS_DIR="$T/runs" FACTORY_WORK_DIR="$T/work"
  unset FACTORY_SIGNING_KEY FACTORY_DASHBOARD_URL
  make_v2_workspace "$T/products/on" '[{"name":"api","url":"file:///x","branch":"main"}]'
  make_v2_workspace "$T/products/off" '[{"name":"api","url":"file:///x","branch":"main"}]'
  yq -i 'del(.products.off)' "$T/products/catalog.yaml"
}

_names() {
  python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib'); from factory import config; print(' '.join(config.product_names()))"
}

test_product_names_lists_only_enabled() {
  _two
  assert_eq "on" "$(_names)"
  enable_product "$T/products/off"
  assert_eq "off on" "$(_names)"
  enable_product "$T/products/on" false
  assert_eq "off" "$(_names)"
}

test_missing_catalog_enables_nothing() {
  _two
  rm "$T/products/catalog.yaml"
  assert_eq "" "$(_names)"
  local out; out="$("$FACTORY_ROOT/bin/factory-step" L1 on 2>&1 || true)"
  assert_contains "$out" "is not enabled"
  assert_contains "$out" "bin/factory-catalog enable on"
}

test_disabled_product_is_refused_by_worker_and_supervisor() {
  _two
  assert_exit 1 "$FACTORY_ROOT/bin/factory-step" L1 off
  assert_contains "$("$FACTORY_ROOT/bin/factory-supervise" off 2>&1 || true)" "is disabled in"
  assert_exit 0 "$FACTORY_ROOT/bin/factory-supervise" on
}

test_factory_up_skips_disabled() {
  _two
  local out; out="$("$FACTORY_ROOT/bin/factory-up" --steps L1 --once 2>&1)"
  assert_contains "$out" "skipping off"
  assert_exit 1 "$FACTORY_ROOT/bin/factory-up" --product off --steps L1 --once
  enable_product "$T/products/on" false
  out="$("$FACTORY_ROOT/bin/factory-up" --steps L1 --once 2>&1 || true)"
  assert_contains "$out" "no enabled contract-v2 products"
}

test_factory_run_refuses_steps_but_warns_by_hand() {
  _two
  local out rc=0
  out="$("$FACTORY_ROOT/bin/factory-run" --context-only --step L2 --ticket 1 off 2>&1)" || rc=$?
  assert_eq 1 "$rc"; assert_contains "$out" "not enabled"
  out="$("$FACTORY_ROOT/bin/factory-run" --context-only off 2>&1)"
  assert_contains "$out" "warn: product 'off' is not enabled"
  assert_contains "$out" "# Factory context"
  assert_not_contains "$("$FACTORY_ROOT/bin/factory-run" --context-only on 2>&1)" "warn: product"
}

test_dashboard_shows_only_enabled() {
  _two
  local out; out="$("$FACTORY_ROOT/bin/factory-dashboard" --once)"
  assert_contains "$out" '"on"'
  assert_not_contains "$out" '"off"'
}

test_factory_catalog_round_trip() {
  _two
  rm "$T/products/catalog.yaml"
  assert_contains "$("$FC" list)" "off"
  "$FC" enable off --note "pilot" >/dev/null
  assert_file "$T/products/catalog.yaml"
  assert_eq 1 "$(yq '.catalog_version' "$T/products/catalog.yaml")"
  assert_eq true "$(yq '.products.off.enabled' "$T/products/catalog.yaml")"
  assert_eq pilot "$(yq '.products.off.note' "$T/products/catalog.yaml")"
  assert_eq "off" "$(_names)"
  "$FC" disable off >/dev/null
  assert_eq false "$(yq '.products.off.enabled' "$T/products/catalog.yaml")"
  assert_eq pilot "$(yq '.products.off.note' "$T/products/catalog.yaml")"
  assert_eq '[{"product":"off","enabled":false,"onboarded":true}]' \
    "$("$FC" list --json | jq -c '[.[] | select(.product == "off") | {product, enabled, onboarded}]')"
}

test_factory_catalog_refuses_bad_or_unonboarded_names() {
  _two
  mkdir -p "$T/products/bare"
  assert_exit 1 "$FC" enable bare
  assert_exit 1 "$FC" enable "../evil"
  assert_exit 1 "$FC" enable missing
  assert_eq false "$(yq '.products | has("bare")' "$T/products/catalog.yaml")"
}

test_disabled_run_can_still_complete() {
  _two
  printf 'x\n' > "$T/b"
  "$FACTORY_ROOT/trackers/local/adapter" --workspace "$T/products/on" create --title t --body-file "$T/b" --status triage >/dev/null
  local c; c="$("$FACTORY_ROOT/bin/factory-step" claim L2 on)"
  enable_product "$T/products/on" false
  local out; out="$("$FACTORY_ROOT/bin/factory-step" release on --run "$(jq -r .run <<<"$c")" 2>&1 || true)"
  assert_not_contains "$out" "not enabled"
}

test_product_enabled_in_bash() {
  _two
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  assert_exit 0 product_enabled "$T/products" on
  assert_exit 1 product_enabled "$T/products" off
  assert_exit 1 product_enabled "$T/nowhere" on
}

test_products_folder_ignores_all_but_its_agent_docs() {
  local g="$FACTORY_ROOT"
  git -C "$g" check-ignore -q products/catalog.yaml || _fail "catalog.yaml must be ignored"
  git -C "$g" check-ignore -q products/some-product/x || _fail "product folders must be ignored"
  ! git -C "$g" check-ignore -q products/AGENTS.md || _fail "products/AGENTS.md must be tracked"
  ! git -C "$g" check-ignore -q products/CLAUDE.md || _fail "products/CLAUDE.md must be tracked"
  assert_eq "@AGENTS.md" "$(cat "$g/products/CLAUDE.md")"
}

test_map_gaps() {
  local t; t="$(mktmp)"
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  mkdir -p "$t/.factory"
  cp "$FACTORY_ROOT/templates/workspace-skeleton/.factory/AGENTS.md" "$t/.factory/AGENTS.md"
  local out; out="$(map_gaps "$t" || true)"
  assert_contains "$out" "<TODO"
  assert_not_contains "$out" "section"
  printf '# Shop\n\n## Git flow\n\nSee docs/git.md.\n' > "$t/.factory/AGENTS.md"
  out="$(map_gaps "$t" || true)"
  assert_contains "$out" "no '## Architecture' section"
  assert_not_contains "$out" "Git flow"
  { printf '# Shop\n'; for s in "${FACTORY_MAP_SECTIONS[@]}"; do printf '\n## %s\n\n[doc](docs/x.md)\n' "$s"; done; } > "$t/.factory/AGENTS.md"
  assert_exit 0 map_gaps "$t"
}

test_outside_factory_changes() {
  local t; t="$(mktmp)"
  source "$FACTORY_ROOT/bin/lib/contract.sh"
  local d
  for d in "$t" "$t/repos/api"; do
    mkdir -p "$d" && git -C "$d" init -q && echo a > "$d/README.md"
    git -C "$d" add . && git -C "$d" -c user.name=t -c user.email=t@t commit -qm init
  done
  echo repos/ >> "$t/.git/info/exclude"
  mkdir -p "$t/.factory" && echo x > "$t/.factory/repos.yaml"
  assert_exit 0 outside_factory_changes "$t"
  echo b >> "$t/README.md"
  echo c > "$t/repos/api/new.txt"
  local out; out="$(outside_factory_changes "$t" || true)"
  assert_contains "$out" "workspace:  M README.md"
  assert_contains "$out" "repos/api: ?? new.txt"
  assert_not_contains "$out" ".factory"
  assert_exit 1 outside_factory_changes "$t"
}

# A single-repo product has no repos/ folder; zsh must not stop on the unmatched repos/* glob.
test_outside_factory_changes_without_repos_folder_in_bash_and_zsh() {
  local t; t="$(mktmp)"
  git -C "$t" init -q && echo a > "$t/README.md"
  git -C "$t" add . && git -C "$t" -c user.name=t -c user.email=t@t commit -qm init
  echo b >> "$t/README.md"
  local sh out
  for sh in bash zsh; do
    command -v "$sh" >/dev/null || continue
    out="$(cd "$FACTORY_ROOT" && "$sh" -c "source bin/lib/contract.sh; outside_factory_changes '$t'" 2>&1 || true)"
    assert_eq "workspace:  M README.md" "$out" "$sh: expected only the README change, got [$out]"
  done
}
