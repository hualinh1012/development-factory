# Limits

| Limit | Value | On breach |
|---|---|---|
| Review → fix cycles per PR | 3 | Set `needs-human` |
| Implement attempts per ticket | 2 | Set `needs-human` |
| CI-fix attempts per push | 2 | Set `needs-human` |
| Agent runtime per stage run | 60 min | Abort the run, comment on the ticket |

A workspace may lower any of these values (see the precedence rules in the factory `AGENTS.md`), never raise them.

**Counting.** Each stage run that consumes a limit leaves a marker comment on the ticket or PR, for example `<!-- factory:feedback-cycle 2 -->` or `<!-- factory:implement-attempt 1 -->`. The next run counts these markers. The runtime limit is enforced by `bin/factory-run` from `timeout_min` in [stages.yaml](stages.yaml).
