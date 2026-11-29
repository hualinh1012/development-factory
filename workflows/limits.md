# Limits

| Limit | Value | On breach |
|---|---|---|
| Review → fix cycles per PR | 3 | `needs-human` |
| Implement attempts per ticket | 2 | `needs-human` |
| CI-fix attempts per push | 2 | `needs-human` (not yet counted separately: L5 requests changes on red checks, so CI fixes count as review cycles) |
| Clarification rounds per ticket | 3 | `needs-human` |
| Agent runtime per step run | 60 min | Run stopped, claim released, counts as a failed attempt |
| Generation of factory-made tickets | 2 | Triage sends them to `ready-for-human` |

The machine-readable values are `limits:` in [steps.yaml](steps.yaml), with each step's own `timeout_min` and `max_attempts`. A product may lower any of them in its `factory-policy.yaml` (`limits:`), never raise them; the worker ignores looser values.

**Counting.** The step worker counts its own signed markers on the ticket, so no agent can reset a count: failed attempts are `release` markers for the step since the ticket was last handed on, review cycles are L6 reports that handed on to `in-review`, clarification rounds are L2 reports that set `needs-info`. The runtime limit is enforced by `bin/factory-run` from `timeout_min`; the supervisor releases claims older than it.
