#!/usr/bin/env bash
# The factory must stay product-agnostic (spec §3.4).

test_no_product_terms() {
  local hits
  hits="$(cd "$FACTORY_ROOT" && { git grep -inE 'hold-or-fold|holdorfold|poker' -- ':!products' ':!docs/superpowers' ':!tests/fixtures' ':!tests/genericity.test.sh'; git ls-files -o --exclude-standard | grep -v '^products/' | grep -v '^docs/superpowers/' | grep -v '^tests/genericity.test.sh' | grep -v '^tests/fixtures/' | xargs grep -ilE 'hold-or-fold|holdorfold|poker' 2>/dev/null; } || true)"
  assert_eq "" "$hits" "product terms found: $hits"
}
