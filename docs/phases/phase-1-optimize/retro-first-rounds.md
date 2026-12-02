# Retro: the first live rounds

**Date:** 2026-11-28 · **Mode:** chat · **Product:** one single-repo product, batched releases, a person merging and deploying

Three rounds took tickets from L1 to the L10 hand-over: nine went through L2, five got a design, a PR and an L5 approval, and two of those were merged by a person and went on through L7 and L9 to the L10 hand-over. They were the first runs against real GitHub and real agents.

## What worked

- Claims, labels, reports and ticket creation, with several runs at once.
- Triage held the line: it refused open questions, `.github` work and sizes above S.
- L5 found real gaps, and L6 fixed them within the review cap.
- Stopping instead of working around: the conductor stopped before L4 when the base branch didn't exist.

## What didn't

| What happened | Why | Now |
|---|---|---|
| Owner questions never reached two tickets | The agent posted them itself and was refused; the result had no place for them | `comment` in the result; `needs-info` fails without it |
| L9 passed two tickets on the wrong code | Every run shared one checkout, left on an earlier run's branch | A worktree per run; L9 reports the commit |
| Approved PRs stayed drafts, went stale, or were merged already | Human-mode L8 never looked at the PR | The worker marks drafts ready; L8 and the supervisor route every PR |
| Inline review comments couldn't be read | No allowed command shows them | `pr-review.json` |
| A step's limits were only words in chat mode | Sub-agents had the chat's permissions | Every step goes through the launcher |
| Launched runs could not have edited a product under the factory folder | The guard protects that whole folder | Worktrees are outside it |
| PRs a person made, and tickets a person closed, confused the pipeline | It only knew its own reports | It finds people's PRs; closing gives a final status |
| A factory comment could pass for the person's answer | Same account, no marker | Every worker comment is marked |

## Lessons

- Offline tests with fakes passed throughout. The failures were in what surrounds a run: checkouts, permissions, identity, and people acting in between.
- A pass must name what it tested.
- Text the next reader needs goes through the worker, or it can get lost.
- Check claims about the git host against real data: PRs into a non-default branch don't report that they close an issue, whatever their text says.
