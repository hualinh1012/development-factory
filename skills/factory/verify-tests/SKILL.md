---
name: verify-tests
description: "Factory step L9 Automated tests: when the product's test suite fails after a merge, diagnose the failure and write precise failure tickets."
disable-model-invocation: true
---

# Verify tests

Step **L9 Automated tests** ([steps](../../../workflows/steps.md)). The worker's script runs the target repo's `e2e` command (else `test`) on the merged code. You run only when it failed, to turn the output into good failure tickets. The script already set the ticket's outcome; your job is the tickets.

## Factory rules

Read [the factory preamble](../../../skills/_shared/factory-preamble.md) first. You don't fix code here.

## Process

1. Read `failure.log` in the result folder, the ticket, and its merged PR.
2. Group the failures by cause. For each group, find the failing test ids and the most likely culprit (the merged change, a flaky test, or the environment).
3. **Result:** `test-failed` with one `create_tickets` entry per cause: `title` naming the failing behaviour, `body` with the failing test ids, the relevant log lines and your suspicion with its evidence, and `fingerprint` `repo:<repo>|test:<failing test id>`.
