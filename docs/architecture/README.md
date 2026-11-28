# Architecture

**Status:** Accepted · **Version:** 1.0 · 2026-11-28. Target architecture of the factory: ten independent steps that move a ticket from the tracker to a verified release. Files are prefixed with their TOGAF phase.

| Doc | Answers |
|---|---|
| [A-vision.md](A-vision.md) | Why, the ten steps, principles, scope, success measures, roadmap, decision log |
| [B-business-architecture.md](B-business-architecture.md) | Actors, capabilities, step-by-step flow, loops, human checkpoints, business rules, product policy |
| [C-data-architecture.md](C-data-architecture.md) | Who owns each fact, status labels, configuration files, comment markers, step reports |
| [C-application-architecture.md](C-application-architecture.md) | Components, step worker, claim protocol, step catalogue, model tiers, run modes, dashboard, interfaces, gap from Phase 0 |
| [D-technology-architecture.md](D-technology-architecture.md) | Technologies, where steps run, ops repo, dashboard hosting, identities, guardrails, observability |

## Find a fact

Read the one section that owns the fact.

| Fact | Section |
|---|---|
| What each step L1–L10 does | [A §3](A-vision.md#3-the-ten-steps) |
| Principles | [A §4](A-vision.md#4-principles) |
| Layer vs step naming | [A §6](A-vision.md#6-layers-and-steps-naming) |
| Roadmap and phase status | [A §9](A-vision.md#9-where-we-are) |
| Every decision taken (D1–D16) | [A §10](A-vision.md#10-decisions) |
| A step's input, working and output labels; tickets it creates | [B §3](B-business-architecture.md#3-value-stream-ticket-to-verified-release) |
| Loops and their bounds | [B §3 Loops](B-business-architecture.md#loops) |
| Where a person must act | [B §4](B-business-architecture.md#4-human-checkpoints) |
| Business rules BR-1–BR-20 | [B §5](B-business-architecture.md#5-business-rules) |
| Product policy settings and defaults | [B §6](B-business-architecture.md#6-product-policy) |
| Which system owns a fact | [C-data §1](C-data-architecture.md#1-entities-and-owners) |
| The full status label list, kind and consumer | [C-data §2](C-data-architecture.md#2-status-label-catalogue) |
| `repos.yaml` and `factory-policy.yaml` formats | [C-data §3](C-data-architecture.md#3-product-configuration) |
| Comment markers (`claim`, `design`, `report`, …) | [C-data §4](C-data-architecture.md#4-markers-in-tickets-and-prs) |
| Step report and `result.json` formats | [C-data §6](C-data-architecture.md#6-step-report) |
| Components, and what's new | [C-app §2](C-application-architecture.md#2-components), [C-app §9](C-application-architecture.md#9-what-changes-from-phase-0) |
| How a step worker runs one pass | [C-app §3](C-application-architecture.md#3-the-step-worker) |
| Claim protocol, non-atomic label swaps | [C-app §4](C-application-architecture.md#4-claim-protocol) |
| Each step's skill, runner, tools; L3 design output | [C-app §5](C-application-architecture.md#5-step-catalogue) |
| Model tier per step | [C-app §5 Model per step](C-application-architecture.md#model-per-step) |
| Automation vs local mode, conductor skill | [C-app §6](C-application-architecture.md#6-run-modes) |
| Dashboard behaviour and views | [C-app §7](C-application-architecture.md#7-factory-dashboard) |
| Tracker adapter commands | [C-app §8](C-application-architecture.md#8-interfaces) |
| Technology choices | [D §1](D-technology-architecture.md#1-technology-choices) |
| Ops repo, workflows, scaling | [D §2.1](D-technology-architecture.md#21-automation-mode-github-actions-or-any-platform) |
| Local mode | [D §2.2](D-technology-architecture.md#22-local-mode-chat-or-cli-with-sub-agents) |
| Dashboard hosting | [D §2.4](D-technology-architecture.md#24-where-the-dashboard-runs) |
| Bot identity and tokens | [D §3](D-technology-architecture.md#3-identity-and-access) |
| Guardrail layers, prompt-injection defence | [D §4](D-technology-architecture.md#4-guardrails-in-depth) |
| Run-mode cost | [D §7](D-technology-architecture.md#7-capacity-and-cost) |
