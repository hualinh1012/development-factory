# Conformance review after the build: 1.0 against architecture 1.0

**Date:** 2026-11-28 · **Baseline:** `be31fbb` on `phase1-build` (161 tests passing) · **Against:** [architecture 1.0](../../architecture/README.md), as corrected by the [review before the build](conformance-review-before-build.md)

The review before the build found what Phase 0 lacked. This one checks the build itself, section by section. Items already listed as open in the [build log](build.md) (real GitHub and Actions runs, Codex, the first product's v2 migration, fuzzy L1, CI-fix count, SSO) are not repeated.

## Conforms

| Architecture | Checked |
|---|---|
| Principles 1–3 (pull, labels are state, claim first) | Steps only read their input label; no step calls another; claim is two-phase, add-before-remove, loser deletes its comment |
| BR-3, BR-5, BR-6, BR-10, BR-11, BR-12, BR-14 | Stale claims count as attempts; readers skip two-label tickets and the supervisor repairs them; limits counted from signed worker markers; generation and size gates at L2; fingerprints; `off` mode; no run waits |
| BR-8, BR-9 (merge and deploy policy) | `human` by default; factory merge checks verdict on head SHA, two-way door, green checks, size, protected paths, signing key; batch deploy, always verify, rollback, incident ticket |
| BR-13, BR-17 (only tighten; policy owner) | Looser limits and sizes ignored with warnings; contract v2 requires a `CODEOWNERS` owner; guards refuse agent edits to the policy |
| BR-16, BR-19, BR-20 | Every hand-on writes a report comment and notifies the dashboard; only the worker sets labels; every step skill and run context says ticket text is data |
| C-app §5 model tiers | Defaults, L4 by L3 complexity, L6 at least L4's tier, escalation on retry, policy override and pin |
| C-app §6–7, D §2 | Both run modes share claims and steps; dashboard has no storage, rebuilds incrementally, is read-only, uses per-product report tokens |
| D §4 guardrail layers 1–4, 6 | Hooks, adapter allowlists, guardrail files and CI paths, untrusted-input rules, policy |

## Divergences

| # | Finding | Architecture | Severity | Fix | Status |
|---|---|---|---|---|---|
| R1 | Reports record the tier (`tier:medium`) but not the model actually used | C-app §5 "Recorded": tier **and** model, for cost and success per tier | Medium: the evidence for moving a step to a cheaper tier is incomplete | Worker passes the resolved model name back from the launcher and writes `model_name` in the report | **Fixed:** the launcher writes `run.json` (model name, usage) outside the result folder; the report carries `model_name` |
| R2 | No cost anywhere: runs carry no token or spend data, the dashboard's Runs view has no cost column | C-app §7 Runs view "cost"; D §7 "spend per step and tier" | Medium | Adapters extract usage from the agent's JSON output (Claude's `--output-format json` has it); the worker records it in the report | **Fixed** for Claude Code (`agent_usage` reads `total_cost_usd` and tokens); reports carry `usage`, the dashboard shows cost per run, step and tier. Codex: open until its output is verified |
| R3 | Failed runs leave a `release` comment but no `report`, so after a dashboard restart they vanish from the Runs view and the failure counts | BR-16 "after every run"; C-data §1 step report is the record of every run | Medium | Read `release` markers into the run history on rebuild (keeps the attempt count unchanged) | **Fixed:** `release` markers carry `outcome`, `at`, model and cost; the dashboard rebuilds failed runs from them |
| R4 | BR-8 "no human comment is unresolved" is checked only as "nobody requested changes after the verdict"; open review threads are not read | BR-8 | Medium: a factory merge could pass an unanswered human comment | Read review threads (GraphQL `reviewThreads.isResolved`) in `githost.pr_info` | **Fixed:** L8 reads review threads (GraphQL) and refuses on any open thread from a person, on a person's PR comment after the verdict, and when the threads can't be read |
| R5 | The ops workflows check out the factory at `products.yaml`'s `factory_version`, not the version the workspace pins | D §2.1 "each product runs the factory version its workspace pins"; one fact, one place | Low | Read the pin from the workspace's `repos.yaml` before checkout, drop it from `products.yaml` | Open |
| R6 | Success measures only partly computed: median ready-to-PR, review-cap rate and run counts exist; eligible-to-PR rate, merged without human edits, revert rate and factory duplicates do not | A §8, B §7 | Low | Add as data accumulates; the revert rate needs git history, not tickets | Open |
| R7 | The tracker adapter has no `link` command; blockers and split order live in report markers and ticket text | C-app §2 lists "link" | Low | Add `link` using native issue dependencies where the tracker has them | Open |
| R8 | Agents can still create tickets without labels (`gh issue create` passes the guard); only Claude's allowlist stops it, Codex has none | BR-19 "agents create tickets only by listing them in the result" | Low: such tickets enter at L1 and go through triage | Guard denies `gh issue create` in factory runs | Open |
| R9 | In local mode agents use the person's `gh` login, not a step-scoped token | D §3 per-step tokens | Low: accepted by D15 for local mode; worth stating | Document it in D §2.2, or mint App tokens locally when a key is present | Open |
| R10 | Long-run `progress` notifications to the dashboard are not built | C-data §6 ("may") | Optional | None needed for 1.0 | Open |

## Residual risk worth knowing

An agent run with an issues-write token and no command allowlist (Codex today) could set a status label through the raw API. Signed markers keep that from causing a factory merge or resetting a cap, and under the default `human` merge policy a person still merges, so the damage is limited to a misrouted ticket the supervisor or a person will see. This matches D §4 layer 4 ("the guardrails assume an agent might be misled anyway").

## Verdict

The build conforms to the architecture on every business rule and component. The four medium gaps (R1–R4) are fixed on `phase1-build` with tests (166 passing); R5–R10 are low or optional and stay open. Codex usage (part of R2) waits for the first Codex run.
