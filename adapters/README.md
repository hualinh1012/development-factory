# Agent adapters

`bin/factory-run --agent <name>` loads `adapters/<name>/profile.sh`. A profile defines:

| Function | Purpose |
|---|---|
| `agent_bin` | The CLI binary name |
| `agent_install_hint` | One line telling a human how to install it |
| `agent_build_args <interactive\|headless>` | Appends the agent's arguments to the `AGENT_ARGS` array |

`factory-run` provides these variables: `FACTORY`, `WS` (workspace root), `DIR` (working folder), `CTX` (a markdown file listing the three layers, contract docs and skills folder, plus the stage, ticket and allowlist for stage runs), `TMP`, `MODEL`, `PROMPT`, `STAGE_JSON`, `STAGE_EDIT` (`true`/`false`) and `ALLOWED_COMMANDS[]`.

To add an agent (Grok, Gemini, …), add a folder with a `profile.sh`. Nothing else in the factory changes.

## What each adapter enforces

The universal guardrails are the git hooks in `githooks/`, installed in every product repo by `bin/bootstrap.sh`. They apply to every agent and to humans. Adapters add what their agent supports on top of that.

| | Claude Code | Codex |
|---|---|---|
| Layers loaded | Parent `CLAUDE.md` files, plus `--append-system-prompt-file` with the context file | Context file prepended to the prompt (Codex reads `AGENTS.md` only from the git root down) |
| Skills | `--add-dir <factory>`: the factory's `.claude/skills` link to `.agents/skills` | Paths listed in the context file. No `--add-dir`: in Codex it grants write access |
| Pre-tool guards | `PreToolUse` hook → `guards/` | None (Codex has no pre-tool hooks); git hooks still apply |
| Stage allowlist | `--permission-mode dontAsk` + `--allowedTools` from `workflows/stages.yaml`; `--disallowedTools` for edit tools in read-only stages | `--sandbox read-only` when the stage may not edit, else `workspace-write`; command allowlist not expressible |
| Deny rules | `adapters/claude/settings.json` | Sandbox only |
| Guardrail files | `FACTORY_RUN=1` makes the protected-path guard refuse edits to the factory and the workspace's contract files | Same, through the git pre-commit hook only |
| Hook failure | Fails closed: any guard error blocks the call | n/a |

## Verification status

- **Claude Code 2.1.300:** the flags `--add-dir`, `--settings`, `--append-system-prompt-file`, `--allowedTools`, `-p` and `--output-format` are accepted. Skill discovery through `--add-dir` is checked in the Phase 0 exit check.
- **Codex:** written from the Codex CLI documentation; not yet run locally. Open question to check on first run: Codex sandboxes may block network access by default, which would stop `gh` and `git push`. If so, enable network for the sandbox in this profile.
