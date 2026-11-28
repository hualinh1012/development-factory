#!/usr/bin/env bash
# Claude Code PreToolUse hook: runs the factory guards before a tool call.
# Exit 2 blocks the call and shows stderr to the agent.
set -uo pipefail
FACTORY="$(cd "$(dirname "$0")/../../.." && pwd)"
input="$(cat)"
tool="$(jq -r '.tool_name // ""' <<<"$input")"
case "$tool" in
  Bash)
    exec "$FACTORY/guards/check-git-command" "$(jq -r '.tool_input.command // ""' <<<"$input")" ;;
  Edit|Write|MultiEdit)
    exec "$FACTORY/guards/check-protected-path" "$(jq -r '.tool_input.file_path // ""' <<<"$input")" ;;
  NotebookEdit)
    exec "$FACTORY/guards/check-protected-path" "$(jq -r '.tool_input.notebook_path // ""' <<<"$input")" ;;
esac
exit 0
