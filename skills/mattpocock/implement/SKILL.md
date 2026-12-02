---
name: implement
description: "Implement a piece of work based on a spec or set of tickets."
disable-model-invocation: true
---

## Factory rules

Read [the factory preamble](../../../skills/_shared/factory-preamble.md) first. In a factory run this skill is step **L4 Implement**:
- Implement the ticket by the **L3 design comment** on it (the latest one). Where the design is wrong or incomplete, follow the ticket's acceptance criteria and say where you departed in the PR and your summary.
- Work in your run's own checkout (your run context names it). Create a new branch named `factory/<ticket>-<slug>`, started from `origin/<branch>`, where `<branch>` is the repo's `branch` in `repos.yaml` (fetch it first). Open the PR with `--base <branch>`: it may differ from the git host's default branch. Use the repo's `commands` from `repos.yaml` for tests and lint; all green before you push.
- Finish with a PR (MR on GitLab) opened with the command in your run context's allowed commands, linked to the ticket (shape: the `pr` skill and [templates/pr.md](../../../templates/pr.md)), meeting the [PR checklist](../../../rules/pr-checklist.md).
- Draft or ready: your run context's `PR ready` line decides. `person`: open it as a draft (GitHub: `gh pr create --draft`), and a person marks it ready. `factory`: on GitHub open it ready for review (`gh pr create` without `--draft`); the worker marks it ready if it is a draft. A GitLab MR is always opened as a draft (`glab mr create --draft`); with `factory` the worker marks it ready.
- Result: `in-review` with `links.pr`. If the work needs a `protected` path or a decision the design didn't settle, end with `needs-human` and say why.
- "Ask" below means: decide by the ticket and design, or end with `needs-human`.

Implement the work described by the user in the spec or tickets.

If the user passes a ticket reference, fetch it from the issue tracker and state its title before starting. If the reference is ambiguous, ask.

Call the Skill tool with "tdd" where possible, at pre-agreed seams.

Run typechecking regularly, single test files regularly, and the full test suite once at the end.

Once done, call the Skill tool with "code-review" to review the work.

Commit your work to the current branch.
