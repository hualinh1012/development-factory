---
name: design
description: "Factory step L3 Pickup + technical design: check a ready ticket isn't blocked, then write the technical plan and design that L4 implements and L5 reviews against."
disable-model-invocation: true
---

# Design

Step **L3 Pickup + technical design** ([steps](../../../workflows/steps.md)). Input: a ticket in `ready-for-agent` with a target repo. Output: a design comment on the ticket, and a result of `planned`, `blocked` or `needs-human`. You read code; you write no code.

## Factory rules

Read [the factory preamble](../../../skills/_shared/factory-preamble.md) first. Use the `codebase-design` skill's vocabulary (modules, interfaces, seams, depth) and respect the workspace's architecture docs, ADRs and glossary.

## Process

1. **Load.** Read the ticket, its triage brief, every comment, and the workspace's `.factory/AGENTS.md` and `AGENTS.md`. Note the target repo.
2. **Blockers.** List tickets this one depends on (native links, `Blocked by` lines, the brief's order for split work). Any still open → result `blocked` with `blocked_by` (their ids) and a summary of what waits on what. Stop.
3. **Explore** the target repo read-only: the modules the change touches, their tests, their callers. Stop exploring when you can name every file the change edits. Check each against the **Protected paths** in your run context (the factory's CI defaults and the repo's `protected` globs): no agent run may edit them.
4. **Design.** Put the design in the result's `comment` (or a file in the result folder named in `comment_file`), headed `## Technical design`; the worker posts it on the ticket. It has:
   - **Approach**, and the alternatives you rejected with one reason each
   - **Modules and interfaces** touched (file paths)
   - **Data or contract changes**
   - **Test strategy**: which behaviours get which tests, at which seam
   - **Risks**, and whether the change is a one-way door
   - **Open points**: questions a person must answer, or "none"
   A design larger than one screen goes in a doc in the repo's PR instead; the comment then links to where L4 will put it.
5. **Complexity.** `low`: one module, a known pattern, no contract change. `medium`: several modules or a new pattern. `high`: a contract or data change, concurrency, security, or anything you're unsure of.
6. **Result:**
   - `planned` with `design: {"complexity": "low|medium|high", "open_points": <n>}` when L4 can implement it as written.
   - `needs-human` when an open point needs a product owner's decision; the comment's open points are the questions.
   - `needs-human` also when the change turns out larger than `S` or needs a protected path, saying so. When only part of it needs a protected path, list the rest as a follow-up ticket an agent can take, and the protected part for a person. (The worker already hands a ticket sized above the eligible sizes to a person before this run starts.)
