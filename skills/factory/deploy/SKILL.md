---
name: deploy
description: "Factory step L10 Deploy + verify: when a deploy, verification or rollback fails, diagnose it from the logs and write the incident ticket."
disable-model-invocation: true
---

# Deploy

Step **L10 Deploy + verify** ([steps](../../../workflows/steps.md)). The worker's script deploys every `ready-to-deploy` ticket of the product as one batch with the workspace's `deploy.command` (under the `factory` policy; otherwise it hands them to a person as `awaiting-deploy`), then verifies `deployed` tickets with `deploy.verify`, rolling back with `deploy.rollback` on failure. You run only after a failure, to write the incident ticket.

## Factory rules

Read [the factory preamble](../../../skills/_shared/factory-preamble.md) first. You never run deploy, verify or rollback commands yourself.

## Process

1. Read `failure.log` in the result folder (deploy or verify output, and the rollback's output if one ran) and the tickets in the batch.
2. Find the failing check and the most likely cause: which change in the batch, or the environment.
3. **Result:** `deploy-failed` with one `create_tickets` entry: `title` naming the failing check, `body` with the log lines that show it, the batch's tickets, whether rollback ran and worked, and your suspicion with its evidence; `fingerprint` `product:<product>|check:<check name>`.
