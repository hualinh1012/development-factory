# Ticket state machine

The ticket tracker is the state machine: a ticket's **status label** says where the work is. Each workspace maps these factory statuses to its own label strings in its labels doc (see the [workspace contract](../contract/workspace-contract.md)).

## Statuses

| Status | Meaning | Set by |
|---|---|---|
| `triage` | New or updated; not yet assessed | Human or ticket source |
| `needs-info` | Triage asked questions; waiting on the reporter | Triage |
| `ready-for-agent` | Passes the [Definition of Ready](../rules/definition-of-ready.md) **and** the [eligibility rules](../rules/eligibility.md); an agent may implement it | Triage |
| `ready-for-human` | Ready, but a human must implement it | Triage |
| `in-progress` | An implement run (or a human) is working on it | Implement |
| `in-review` | A PR is open and awaiting review | Implement, Feedback |
| `changes-requested` | Review asked for changes | Review, human reviewer |
| `approved` | Review approved; waiting for a human merge | Review |
| `needs-human` | A limit was hit or a judgement call is needed | Any stage |
| `wontfix` | Will not be done (issue is closed) | Triage, human |

Size labels: `XS`, `S`, `M`, `L` (set by triage).

**Rules**
- Status labels are **exclusive**: when you set a new status, remove the previous status label in the same operation.
- **Done** is a closed ticket, closed by the merged PR. `wontfix` tickets are closed with that label.
- A run never waits for a human. It sets a status and ends; the human's change starts the next run.

## Transitions

```
triage ──unclear──▶ needs-info ──(reporter answers)──▶ triage
triage ──ready, eligible──▶ ready-for-agent ──▶ in-progress ──▶ in-review ──▶ approved ──(human merge)──▶ closed
triage ──ready, not eligible──▶ ready-for-human                    ▲            │
triage ──won't do──▶ wontfix (closed)                              └─ changes-requested ◀┘
any ──limit hit / judgement needed──▶ needs-human
```

Limits on the loops are in [limits.md](limits.md).
