---
name: implement
description: "Implement a piece of work based on a spec or set of tickets."
disable-model-invocation: true
---

## Factory rules

Read [the factory preamble](../_shared/factory-preamble.md) first. In a factory run:
- Only implement tickets in `ready-for-agent`; set `in-progress` when you start (leave `<!-- factory:implement-attempt N -->`, see [limits](../../../workflows/limits.md)).
- Work on a new branch, never the default branch. Use the repo's `commands` from `repos.yaml` for tests and lint.
- Finish with a **draft PR** linked to the ticket (shape: the `pr` skill and [templates/pr.md](../../../templates/pr.md)), meeting the [PR checklist](../../../rules/pr-checklist.md); then set `in-review`. Never merge.
- Never edit `protected` paths; if the work needs one, stop and set `needs-human`.

Implement the work described by the user in the spec or tickets.

If the user passes a ticket reference, fetch it from the issue tracker and state its title before starting. If the reference is ambiguous, ask.

Call the Skill tool with "tdd" where possible, at pre-agreed seams.

Run typechecking regularly, single test files regularly, and the full test suite once at the end.

Once done, call the Skill tool with "code-review" to review the work.

Commit your work to the current branch.
