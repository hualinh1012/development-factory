---
name: sweep
description: "Factory Sweep stage: nightly pass over open tickets and PRs that nudges stuck work, closes stale PRs, and posts a digest with metrics."
disable-model-invocation: true
---

# Sweep

The **Sweep** stage of the factory ([stages](../../../workflows/stages.md)). It runs on a schedule (nightly), from the workspace root. It never edits code.

## Factory rules

Read [the factory preamble](../_shared/factory-preamble.md) first. Sweep may only comment, label and close PRs, as the `sweep` allowlist in [stages.yaml](../../../workflows/stages.yaml) permits.

## Process

1. **Collect.** Using the tracker doc, list open tickets with a factory status and open PRs in every repo in `repos.yaml`, with their last-activity times.
2. **Stuck work.** For tickets in `in-progress` or `in-review` with no activity for more than 24 hours: comment `<!-- factory:sweep-nudge -->` with what's waiting and on whom. If a nudge from a previous sweep is already the latest activity, set `needs-human` instead.
3. **Limit breaches.** For tickets whose marker counts exceed [limits.md](../../../workflows/limits.md) but aren't in `needs-human`, set `needs-human` and say which limit.
4. **Stale PRs.** For agent PRs with no activity for 14 days: comment `<!-- factory:sweep-stale -->` saying the PR closes at the next sweep unless someone responds. On a later sweep, if that comment is still the latest activity, close the PR and set its ticket to `needs-human`.
5. **Metrics.** From `runs/*.jsonl` (in the factory) and the tracker, compute what you can of the spec's success metrics:
   - share of eligible tickets that produced a PR
   - share of agent PRs merged without human code edits
   - median `ready-for-agent` → PR-opened time
   - share of PRs that hit the review-loop cap
   - run counts by outcome and by stage

   Mark any metric you couldn't compute as `n/a`, with the reason.
6. **Digest.** Post one comment per day on the workspace's digest ticket (create it once, titled `Factory digest`, and reuse it). The comment holds: what changed since the last sweep, what you nudged or closed, what is in `needs-human`, and the metrics.

Act only on items carrying a factory status label. Never touch other tickets or PRs.
