#!/usr/bin/env bash
# OpenAI Codex CLI adapter. See adapters/README.md for what is and isn't enforced.

agent_bin() { echo codex; }
agent_install_hint() { echo "npm install -g @openai/codex"; }
# not yet run locally: `codex login status` exits non-zero when signed out (Codex CLI docs)
agent_auth_check() { codex login status >/dev/null 2>&1; }
agent_login_hint() { echo "codex login"; }

agent_build_args() {
  local mode="$1" preamble
  # Codex only reads AGENTS.md from the git root down, so hand it the layers explicitly.
  # No --add-dir: in Codex it grants *write* access, and the factory and workspace hold the
  # guardrail configuration. Codex's sandbox can still read files outside the working folder.
  preamble="$(cat "$CTX")"
  local text="$preamble"
  [[ -n "$PROMPT" ]] && text+=$'\n\n'"$PROMPT"
  if [[ "$mode" == headless ]]; then
    local sandbox=read-only
    [[ "$STEP_EDIT" == true ]] && sandbox=workspace-write
    AGENT_ARGS+=(exec --cd "$DIR" --sandbox "$sandbox" --json)
    # the result folder is the one place every step writes (result.json); not yet verified that
    # Codex honours --add-dir under a read-only sandbox
    [[ -n "${RESULT_DIR:-}" ]] && AGENT_ARGS+=(--add-dir "$RESULT_DIR")
  else
    AGENT_ARGS+=(--cd "$DIR")
  fi
  [[ -n "$MODEL" ]] && AGENT_ARGS+=(--model "$MODEL")
  AGENT_ARGS+=("$text")
  return 0
}
