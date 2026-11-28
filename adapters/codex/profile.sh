#!/usr/bin/env bash
# OpenAI Codex CLI adapter. See adapters/README.md for what is and isn't enforced.

agent_bin() { echo codex; }
agent_install_hint() { echo "npm install -g @openai/codex"; }

agent_build_args() {
  local mode="$1" preamble
  # Codex only reads AGENTS.md from the git root down, so hand it the layers explicitly.
  preamble="$(cat "$CTX")"
  local text="$preamble"
  [[ -n "$PROMPT" ]] && text+=$'\n\n'"$PROMPT"
  if [[ "$mode" == headless ]]; then
    local sandbox=read-only
    [[ "$STAGE_EDIT" == true ]] && sandbox=workspace-write
    AGENT_ARGS+=(exec --cd "$DIR" --add-dir "$FACTORY" --add-dir "$WS" --sandbox "$sandbox" --json)
  else
    AGENT_ARGS+=(--cd "$DIR" --add-dir "$FACTORY" --add-dir "$WS")
  fi
  [[ -n "$MODEL" ]] && AGENT_ARGS+=(--model "$MODEL")
  AGENT_ARGS+=("$text")
  return 0
}
