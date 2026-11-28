#!/usr/bin/env bash
# Claude Code adapter. Sourced by bin/factory-run, which provides:
#   FACTORY WS DIR CTX TMP MODEL PROMPT STAGE_JSON STAGE_EDIT ALLOWED_COMMANDS[]
# and expects agent_bin, agent_install_hint and agent_build_args (fills AGENT_ARGS[]).

agent_bin() { echo claude; }
agent_install_hint() { echo "curl -fsSL https://claude.ai/install.sh | bash"; }

agent_build_args() {
  local mode="$1"
  # settings with the hook path resolved to this factory checkout
  sed "s#__FACTORY__#$FACTORY#g" "$FACTORY/adapters/claude/settings.json" > "$TMP/claude-settings.json"
  if [[ "$mode" == headless ]]; then
    # dontAsk: anything not explicitly allowed is refused (no prompts, no user-level allow rules)
    local tools="Read,Grep,Glob,Task" c
    [[ "$STAGE_EDIT" == true ]] && tools+=",Edit,Write"
    for c in "${ALLOWED_COMMANDS[@]+"${ALLOWED_COMMANDS[@]}"}"; do tools+=",Bash($c:*)"; done
    AGENT_ARGS+=(-p "$PROMPT" --output-format json --permission-mode dontAsk --allowedTools "$tools")
    [[ "$STAGE_EDIT" == true ]] || AGENT_ARGS+=(--disallowedTools "Edit,Write,MultiEdit,NotebookEdit")
  fi
  AGENT_ARGS+=(--add-dir "$FACTORY" --add-dir "$WS"
    --settings "$TMP/claude-settings.json"
    --append-system-prompt-file "$CTX")
  [[ -n "$MODEL" ]] && AGENT_ARGS+=(--model "$MODEL")
  return 0
}
