---
name: feedback
description: "Factory step L6 Fix comments: address review comments on a factory PR with new commits on the same branch."
disable-model-invocation: true
---

# Feedback

Step **L6 Fix comments** of the factory ([steps](../../../workflows/steps.md)). It runs when a ticket is in `changes-requested`: L5 or a person asked for changes on its PR, or the PR conflicts or has failed checks.

## Factory rules

Read [the factory preamble](../../../skills/_shared/factory-preamble.md) first. The worker enforces the review-loop cap before your run starts, so every run you get is within it.

## Process

1. **Load the work.** Read the ticket (`ticket.json` in the result folder), its L3 design comment and its PR (MR on GitLab; the allowed commands in your run context), the PR diff, the reviews, comments and inline threads in `pr-review.json` (your run context names it), and the latest factory report on the ticket. Every unresolved thread and every human comment since the last factory commit is yours to address. State the PR and ticket you're working on.
2. **Work in your run's checkout**, already detached at the PR's head (`git rev-parse --show-toplevel` first). Commit there; don't check the branch out.
3. **Conflicts and checks.** When the latest report says the PR conflicts, `git fetch origin` and `git merge origin/<base>`, and resolve with both sides' intent; when it names failed checks, read the checks with the allowed command in your run context and fix the cause. A guard that blocks the merge commit, or a conflict you can't settle → `needs-human`.
4. **Address each comment.** For each one: fix it test-first with the `tdd` skill, or, if you disagree, reply with a concrete reason instead of changing code. A finding about the PR description (a missing checklist or section) is fixed in the description: write the whole new body to a file in the result folder and replace it with the PR edit command in your run context; that needs no commit. Blocking findings from the [review rubric](../../../rules/review-rubric.md) are fixed or escalated, every one.
5. **Verify.** Run the repo's `commands` (tests and lint) from `repos.yaml`. All green before you push.
6. **Push** normal commits with the push command in your run context; history stays as it is.
7. **Report.** Comment on the PR: what changed per comment, what you declined and why.
8. **Result:** `in-review` with `links.pr`, or `needs-human` when a comment needs a decision you can't make.

A comment asking for work outside the ticket's scope gets a reply that it needs its own ticket; list that ticket in `create_tickets` (with a `fingerprint`) instead of doing the work.
