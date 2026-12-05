#!/usr/bin/env bash
# Claude Code adapter. Sourced by bin/factory-run, which provides:
#   FACTORY WS DIR CTX TMP MODEL PROMPT STEP_JSON STEP_EDIT RESULT_DIR ALLOWED_COMMANDS[]
# and expects agent_bin, agent_install_hint and agent_build_args (fills AGENT_ARGS[]).

agent_bin() { echo claude; }
# a run started from inside a Claude Code chat is its own session: it must not inherit the chat's
agent_unset_env() {
  echo "CLAUDECODE CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_SESSION_ID CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_HOST_SESSION_ID
    CLAUDE_CODE_MESSAGING_SOCKET CLAUDE_CODE_MESSAGING_TOKEN CLAUDE_CODE_TERMINAL_MCP_TOOLS CLAUDE_CODE_CHILD_NOTES_DIR
    CLAUDE_CODE_SIMPLE CLAUDE_CODE_SESSION_ATTENDED"
}
agent_install_hint() { echo "curl -fsSL https://claude.ai/install.sh | bash"; }
# headless runs need a sign-in that still works: an expired one makes every run exit 1 with no result
agent_auth_check() { claude auth status --json 2>/dev/null | jq -e '.loggedIn == true' >/dev/null; }
agent_login_hint() { echo "claude auth login (or run claude and type /login)"; }

agent_build_args() {
  local mode="$1"
  # settings with the hook path resolved to this factory checkout
  sed "s#__FACTORY__#$FACTORY#g" "$FACTORY/adapters/claude/settings.json" > "$TMP/claude-settings.json"
  if [[ "$mode" == headless ]]; then
    # dontAsk: anything not explicitly allowed is refused (no prompts, no user-level allow rules).
    # Edit and Write stay available so every step can write result.json; in read-only steps the
    # PreToolUse guard (FACTORY_EDIT=false) refuses any path outside the result folder.
    local tools="Read,Grep,Glob,Task,Edit,Write" c
    for c in "${ALLOWED_COMMANDS[@]+"${ALLOWED_COMMANDS[@]}"}"; do tools+=",Bash($c:*)"; done
    AGENT_ARGS+=(-p "$PROMPT" --output-format json --permission-mode dontAsk --allowedTools "$tools")
    [[ "$STEP_EDIT" == true ]] || AGENT_ARGS+=(--disallowedTools "MultiEdit,NotebookEdit")
    [[ -n "${RESULT_DIR:-}" ]] && AGENT_ARGS+=(--add-dir "$RESULT_DIR")
  fi
  AGENT_ARGS+=(--add-dir "$FACTORY" --add-dir "$WS"
    --settings "$TMP/claude-settings.json"
    --append-system-prompt-file "$CTX")
  [[ -n "$MODEL" ]] && AGENT_ARGS+=(--model "$MODEL")
  return 0
}

# agent_usage <output file>: usage of a headless run as JSON (cost_usd and token counts), from
# the result object `--output-format json` prints. Optional for adapters.
agent_usage() {
  jq -c 'select(type == "object" and (has("total_cost_usd") or has("usage")))
    | {cost_usd: .total_cost_usd, input_tokens: .usage.input_tokens, output_tokens: .usage.output_tokens,
       cache_read_tokens: .usage.cache_read_input_tokens, cache_write_tokens: .usage.cache_creation_input_tokens}
    | with_entries(select(.value != null))' "$1" | tail -1
}
