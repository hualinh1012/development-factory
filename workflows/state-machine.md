# Ticket state machine

The ticket tracker is the state machine: a ticket's one factory **status label** says where the work is ([BR-15](../docs/architecture/B-business-architecture.md#5-business-rules)). Each workspace maps these statuses to its own label strings in its labels doc (see the [workspace contract](../contract/workspace-contract.md)). The machine-readable list, with each status's kind and consumer, is `statuses:` in [steps.yaml](steps.yaml); which step sets each one is in [steps.md](steps.md).

| Kind | Statuses |
|---|---|
| Queue (a step picks it) | *(none)* → L1, `triage` → L2, `ready-for-agent` → L3, `planned` → L4, `in-review` → L5, `changes-requested` → L6, `approved` → L8, `merged` → L7, `ready-to-test` → L9, `ready-to-deploy` and `deployed` → L10 |
| Working (a run holds the claim) | `intake`, `triaging`, `designing`, `implementing`, `reviewing`, `fixing`, `merging`, `harvesting`, `testing`, `deploying`, `verifying` |
| Waiting on a person | `needs-info` (reporter), `ready-for-human`, `needs-human` (product owner), `awaiting-merge` (reviewer), `awaiting-deploy`, `deploy-failed` (operator), `test-failed` |
| Waiting on the supervisor | `blocked` (back to `ready-for-agent` when its blockers close) |
| Final (closed) | `done`, `wontfix` |

Size labels: `XS`, `S`, `M`, `L` (set by the worker from L2's result).

## Rules

- **Only the step worker sets status labels** ([BR-19](../docs/architecture/B-business-architecture.md#5-business-rules)), plus people, whose changes are authoritative. Agents end their runs with a result.
- **One status at a time.** A swap adds the new label before removing the old one, so a ticket briefly carries two. Readers skip a ticket with two labels; the supervisor repairs one left that way.
- **Claim before work.** A run moves a ticket from a queue status to its working status first ([claim protocol](../docs/architecture/C-application-architecture.md#4-claim-protocol)).
- **Runs never wait for a person.** A step that needs one sets a waiting status and ends; the person's change (or the supervisor noticing it) starts the next run.
- **Only a ready PR waits for a merge.** L8, and the supervisor while a PR waits in `awaiting-merge`, send it back: conflicts or failed checks → `changes-requested`, new commits since L5's verdict → `in-review`, closed without merging → `needs-human`.
- **A person may do the work.** Take a `ready-for-human` ticket (or any other), open PRs against the repo's `branch`, and set `in-review`. The factory finds PRs linked to the ticket, saying `Refs #n`, or named in a comment on it, in the product's own repos. It reviews each open one; when all are merged already, the ticket goes to `merged` without a verdict. A missing PR, a wrong base, or changes on protected paths come back as `needs-human`.
- **Closing a ticket takes it out.** The supervisor sets `done` (closed as completed) or `wontfix` (not planned), and a run in progress loses its claim. A reopened `done` ticket goes back to `triage`; a `wontfix` one stays parked, open or closed, until a person sets `triage`. PRs say `Refs`, not `Closes`, so that merging doesn't close the ticket before L7–L10.
- **Every run reports** as a comment on the ticket.

## Transitions

```
(none) ─L1─▶ triage ─L2─▶ ready-for-agent ─L3─▶ planned ─L4─▶ in-review ─L5─▶ approved ─L8─▶ merged ─L7─▶ ready-to-test
                │  ▲                    │                        ▲     │                  │                         │
                │  └─ needs-info ◀──────┤ blocked ─(supervisor)─┘     │                  └▶ awaiting-merge         L9
                ├─▶ ready-for-human     │                    fixing ◀─┴ changes-requested     (person merges)       │
                └─▶ wontfix             └──────── in-review ◀─L6─┘                                           ready-to-deploy
                                                                                                                    │ L10
                                         done ◀─L10 verify─ deployed ◀─ deploy (factory) or a person (awaiting-deploy)
any ──limit hit / judgement needed──▶ needs-human              test-failed, deploy-failed: a failure ticket re-enters at L1
```

Loop caps are in [limits.md](limits.md).
