#!/usr/bin/env bash
# Claude Code PreToolUse hook: runs the factory guards before a tool call.
# Exit 2 blocks the call and shows stderr to the agent. Fails closed: any guard error blocks.
set -uo pipefail
FACTORY="$(cd "$(dirname "$0")/../../.." && pwd)"

block() { echo "factory guard: $*" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || block "jq is not installed, so tool calls can't be checked"

input="$(cat)"
tool="$(jq -r '.tool_name // ""' <<<"$input" 2>/dev/null)" || block "unreadable hook input"
cwd="$(jq -r '.cwd // ""' <<<"$input")"
[[ -n "$cwd" && -d "$cwd" ]] && cd "$cwd"

run_guard() {
  "$@"
  local rc=$?
  [[ $rc -eq 0 || $rc -eq 2 ]] && exit "$rc"
  block "guard $(basename "$1") failed (exit $rc); blocking to be safe"
}

case "$tool" in
  Bash) run_guard "$FACTORY/guards/check-git-command" "$(jq -r '.tool_input.command // ""' <<<"$input")" ;;
  Edit|Write|MultiEdit) run_guard "$FACTORY/guards/check-protected-path" "$(jq -r '.tool_input.file_path // ""' <<<"$input")" ;;
  NotebookEdit) run_guard "$FACTORY/guards/check-protected-path" "$(jq -r '.tool_input.notebook_path // ""' <<<"$input")" ;;
esac
exit 0
