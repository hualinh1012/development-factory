---
name: harvest
description: "Factory step L7 Feedback + tech debt: after merge, turn non-blocking review feedback and tech debt from the shipped change into follow-up tickets."
disable-model-invocation: true
---

# Harvest

Step **L7 Feedback + tech debt** ([steps](../../../workflows/steps.md)). Input: a ticket in `merged`. You read the merged PR and list follow-ups; the worker creates them, deduplicated by fingerprint, and they re-enter at L1.

## Factory rules

Read [the factory preamble](../../../skills/_shared/factory-preamble.md) first.

## Process

1. **Load** the ticket, its design comment and the merged PR: diff (the PR diff command in your run context's allowed commands), the PR description's notes, and the reviews, comments and inline threads in `pr-review.json` (your run context names it). Your checkout is the base branch after the merge.
2. **Collect** findings that shipped unresolved: non-blocking review comments nobody addressed, `TODO`/`FIXME` lines the PR added, shortcuts the PR or design called out, and tests the design planned that are missing.
3. **Filter.** Keep a finding when it names a concrete change in a concrete place. Drop style preferences and anything already tracked (`open-tickets.json` in the result folder; on GitHub `gh issue list --state open --search "<words>"` also works).
4. **Result:** `ready-to-test`, with one `create_tickets` entry per finding:
   - `title`: the change, imperative
   - `body` (or `body_file` in the result folder): what, where (file and line), why, and a link to the PR comment
   - `fingerprint`: `repo:<repo>|kind:<review|techdebt|missing-test>|file:<path>|what:<short-slug>`. The slug names the finding (`missing-null-check`), so two findings in one file differ and the same finding later matches
   An empty list is a fine result. The summary says how many follow-ups and why.
