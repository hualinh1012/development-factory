#!/usr/bin/env bash
# Tests for adapters/claude/hooks/pretooluse.sh.

H="$FACTORY_ROOT/adapters/claude/hooks/pretooluse.sh"

_in_repo() { local t; t="$(mktmp)"; make_repo "$t/r"; make_bare_from "$t/r" "$t/r.git"; cd "$t/r"; }

test_hook_denies_push_main() {
  _in_repo
  local rc=0; echo '{"tool_name":"Bash","tool_input":{"command":"git push origin main"}}' | "$H" 2>/dev/null || rc=$?
  assert_eq 2 "$rc"
}
test_hook_allows_read() {
  _in_repo
  local rc=0; echo '{"tool_name":"Read","tool_input":{"file_path":"x"}}' | "$H" || rc=$?
  assert_eq 0 "$rc"
}
test_hook_denies_protected_edit() {
  local ws; ws="$(mktmp)/ws"
  make_workspace "$ws" '[{"name":"api","url":"file:///x","branch":"main","protected":["secret/**"]}]'
  mkdir -p "$ws/repos/api/secret"
  local rc=0; echo "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$ws/repos/api/secret/a.txt\"}}" | "$H" 2>/dev/null || rc=$?
  assert_eq 2 "$rc"
}
