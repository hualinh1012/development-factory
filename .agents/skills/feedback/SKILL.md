---
name: feedback
description: "Factory Feedback stage: address review comments on an agent PR with new commits on the same branch, within the loop cap."
disable-model-invocation: true
---

# Feedback

The **Feedback** stage of the factory ([stages](../../../workflows/stages.md)). It runs when a ticket moves to `changes-requested`, or when a human comments on an agent PR.

## Factory rules

Read [the factory preamble](../_shared/factory-preamble.md) first. Never merge, never push to the default branch, never force-push, never edit `protected` paths.

## Process

1. **Load the work.** Read the ticket and its PR (tracker doc commands), the PR diff, every unresolved review comment and every human comment since the last factory commit. State the PR and ticket you're working on.
2. **Count cycles.** Count the `<!-- factory:feedback-cycle N -->` markers on the PR. If this run would be cycle 4 or more (the cap in [limits.md](../../../workflows/limits.md) is 3 review → fix cycles per PR, or the workspace's stricter value), don't change code: comment with a summary of what's still open, set `needs-human`, and stop.
3. **Check out the PR branch** in the target repo (`git rev-parse --show-toplevel` first). Never create a new branch.
4. **Address each comment.** For each one: fix it test-first with the `tdd` skill, or, if you disagree, reply with a concrete reason instead of changing code. Blocking findings from the [review rubric](../../../rules/review-rubric.md) must be fixed or escalated, never ignored.
5. **Verify.** Run the repo's `commands` (tests and lint) from `repos.yaml`. All green before you push.
6. **Push** normal commits to the same branch (no force-push, no history rewrite).
7. **Report.** Comment on the PR: what changed per comment, what you declined and why, and the marker `<!-- factory:feedback-cycle N -->` for this cycle. Set the ticket to `in-review`.

If the review asks for something outside the ticket's scope, don't do it. Reply that it needs its own ticket and suggest one.
