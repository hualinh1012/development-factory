# Factory preamble

Shared by every factory-adapted skill. When this skill runs inside a factory product tree (a `repos.yaml` exists at or above your working directory), do this first:

1. **Find the workspace:** the nearest `repos.yaml` above you. Its folder is the workspace root.
2. **Read the contract docs** the [workspace contract](../../../contract/workspace-contract.md) guarantees: the issue-tracker doc and the labels doc (paths in `repos.yaml` under `agents:`, defaults `docs/agents/issue-tracker.md` and `docs/agents/triage-labels.md`), plus the workspace `AGENTS.md`. Use them for every tracker command and label name. Never guess them.
3. **Apply the stricter rule:** factory rules ([AGENTS.md](../../../AGENTS.md)) win unless the workspace or repo states a *stricter* value. Ignore looser values and say so.
4. **Statuses** are the factory statuses in the [state machine](../../../workflows/state-machine.md), mapped to labels by the labels doc. Status labels are exclusive: remove the old one when you set a new one.
5. **Git safety:** `cd` into the target repo and check `git rev-parse --show-toplevel` before any git command. Never push to the default branch, force-push, merge, or skip hooks.
6. **Limits:** respect [limits.md](../../../workflows/limits.md) and leave the counting markers it describes.
7. **Unattended runs** (started by `bin/factory-run --stage`): never wait for a human. Where the skill says "ask" or "wait for direction", decide by the factory rules, record the decision in a ticket comment, and set `needs-human` when a judgement call is genuinely required.

Outside a factory product tree, ignore this preamble and follow the skill as written.
