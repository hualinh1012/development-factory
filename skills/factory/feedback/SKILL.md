---
name: feedback
description: "Factory step L6 Fix comments: address review comments on a factory PR with new commits on the same branch."
disable-model-invocation: true
---

# Feedback

Step **L6 Fix comments** of the factory ([steps](../../../workflows/steps.md)). It runs when a ticket is in `changes-requested`: L5 or a person asked for changes on its PR.

## Factory rules

Read [the factory preamble](../../../skills/_shared/factory-preamble.md) first. The worker enforces the review-loop cap before your run starts, so every run you get is within it.

## Process

1. **Load the work.** Read the ticket, its L3 design comment and its PR (tracker doc commands), the PR diff, every unresolved review comment and every human comment since the last factory commit. State the PR and ticket you're working on.
2. **Check out the PR branch** in the target repo (`git rev-parse --show-toplevel` first). Stay on that branch.
3. **Address each comment.** For each one: fix it test-first with the `tdd` skill, or, if you disagree, reply with a concrete reason instead of changing code. Blocking findings from the [review rubric](../../../rules/review-rubric.md) are fixed or escalated, every one.
4. **Verify.** Run the repo's `commands` (tests and lint) from `repos.yaml`. All green before you push.
5. **Push** normal commits to the same branch; history stays as it is.
6. **Report.** Comment on the PR: what changed per comment, what you declined and why.
7. **Result:** `in-review` with `links.pr`, or `needs-human` when a comment needs a decision you can't make.

A comment asking for work outside the ticket's scope gets a reply that it needs its own ticket; list that ticket in `create_tickets` (with a `fingerprint`) instead of doing the work.
