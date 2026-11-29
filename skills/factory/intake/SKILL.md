---
name: intake
description: "Factory step L1 Intake: decide whether a new ticket duplicates an open one. The worker's script handles exact duplicates; this skill is the agent fallback for fuzzy ones."
disable-model-invocation: true
---

# Intake

Step **L1 Intake** ([steps](../../../workflows/steps.md)). The step worker's script already closes exact duplicates (same fingerprint, same title) and queues everything else for triage. You run only when a person or the conductor asks for a fuzzy duplicate check.

## Factory rules

Read [the factory preamble](../../../skills/_shared/factory-preamble.md) first.

## Process

1. Read the new ticket.
2. List the open tickets with a factory status (tracker doc) and read the ones whose titles or areas overlap.
3. A **duplicate** asks for the same outcome in the same place, whatever the wording. A related ticket that asks for something else is not one.
4. **Result:** `wontfix` with `links.duplicate_of` and a summary naming the original, or `triage` with a one-line summary. When two tickets each hold part of the request, `triage`, and say so in the summary so L2 can merge them.
