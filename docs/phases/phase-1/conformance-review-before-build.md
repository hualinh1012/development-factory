# Conformance review before the build: Phase 0 against architecture 1.0

**Date:** 2026-11-28 · **Baseline:** `113cdcf` on `phase0-scaffold` (120 tests passing) · **Against:** [architecture 1.0](../../architecture/README.md)

The review has two parts: defects inside the architecture documents, and gaps between the code and the architecture. Each finding names its resolution; the [build log](build.md) says where each one landed.

## 1. Defects in the architecture documents

| # | Finding | Where | Resolution |
|---|---|---|---|
| A1 | The run-log example has the key `model` twice | C-data §5 | One `model` key (`tier:<t>`), plus `model_name` |
| A2 | Who writes the L5 verdict is contradictory: §4 says L5 writes it "through its review", §6 and BR-19 say the agent only writes `result.json`. If the agent writes the verdict, an agent in any step holding the same App token can also write one, and L8 would merge on it | C-data §4, §6; BR-8 | The **worker** posts the verdict marker on the PR from L5's `result.json`, after checking the PR head SHA. Worker markers that steer the pipeline (`report`, `verdict`) carry an HMAC signature made with a key only the worker holds; L8 and the supervisor ignore unsigned or badly signed markers. Under the `factory` merge policy, a product without a signing key gets `awaiting-merge` |
| A3 | BR-8 requires "the PR's merge risk says two-way door", but no marker or result field records it | BR-8, C-data §4, §6 | `result.json` for L5 carries `merge_risk` (`two-way` / `one-way`); it is part of the signed verdict marker |
| A4 | The tracker adapter interface has no way to list tickets with *no* status (L1's queue), close a ticket, or create the labels | C-app §8 | Add `list --status none`, `close <id> --status done\|wontfix` and `ensure-labels` |
| A5 | "Since the ticket entered the input status" in the claim protocol isn't observable from labels | C-app §4 | Define it: claims after the latest `report` or `release` marker on the ticket |
| A6 | L1 claims tickets with no status, but `(none) → intake` isn't a label swap; and a release from `intake` must remove the label | C-app §4 | The claim adds `intake`; release from L1 removes it |
| A7 | The step that resolves "which repo" for L3–L9 is never stated, so later steps can't find the repo | B §3, C-data §6 | L2's `result.json` carries `repo`; the worker records it in the report, and later steps read the latest report that names a repo |
| A8 | `blocked` → `ready-for-agent` needs the blocker list, which no marker carries | B §3, C-data §4 | L3's result carries `blocked_by`; the worker writes `<!-- factory:blocked-by tickets=… -->` |
| A9 | Clarification rounds (3) appear in BR-6 but not in `workflows/limits.md` | BR-6 | Added to `limits.md` and to the step definitions |
| A10 | Counters (`attempt`, `feedback-cycle`, `clarify-round`) are separate markers that agents were told to write, so an agent can reset its own cap | C-data §4 | The worker counts its own signed `report` and `release` markers instead; the separate counter markers are dropped |
| A11 | Read-only steps (L2, L3, L5) must still write `result.json`, but an agent with edits switched off can't write any file | C-app §3 | Agents may write only inside the run's result folder in read-only steps; the protected-path guard enforces it |
| A12 | The Reporter is listed as `bin/lib/report.sh`; the rest of the worker is Python | C-app §2 | One Python module, `bin/lib/factory/report.py` |
| A13 | A §6 says the Phase 0 code still uses L1/L2/L3 for layers. It no longer does | A §6 | Sentence removed |
| A14 | Nothing moves an answered `needs-info` ticket back to `triage`: B §3 says "L2's next run picks it up", but L2 only reads `triage` | B §3, C-app §2 | The supervisor moves `needs-info` → `triage` when a comment without factory markers follows L2's latest report |

## 2. Gaps between the code and the architecture

Everything in [C-app §9](../../architecture/C-application-architecture.md#9-what-changes-from-phase-0) was still to do. In detail:

| # | Gap | Architecture | Phase 0 code |
|---|---|---|---|
| G1 | Ten steps plus supervisor | `workflows/steps.yaml`, 32 statuses | `stages.yaml`, five stages, ten statuses |
| G2 | Tracker adapter | `trackers/<type>/adapter`, labels only | None; agents ran `gh issue edit` themselves |
| G3 | Step worker and claim protocol | `bin/factory-step` | None |
| G4 | Only the worker sets labels (BR-19) | Agents write `result.json` | The preamble and four skills tell agents to set labels; `gh issue edit` in every allowlist |
| G5 | Ticket text is data (BR-20) | Every step skill says so | No skill says so |
| G6 | Protected CI and policy files (BR-7, BR-17) | `.github/workflows/**` and other CI config protected by default; `factory-policy.yaml` never agent-editable | Neither protected |
| G7 | Labels guard | No agent can change status labels | Agents could run `gh issue edit --add-label` and `gh label` |
| G8 | Contract v2 | `tracker`, `deploy`, `commands.e2e`, `factory-policy.yaml` with a `CODEOWNERS` owner, all 32 statuses mapped | v1 only |
| G9 | Product policy | Step modes, lower limits, eligible sizes, model overrides | None |
| G10 | Model tiers | Tier per step, by complexity for L4/L6, escalate on retry, `adapters/<a>/models.yaml` | `--model` passthrough only |
| G11 | Launcher | `--step`, `--run`, tier; result folder | `--stage` |
| G12 | Supervisor | Script: stale claims, transitions, blocked, `awaiting-merge` → `merged`, limits | An agent skill (`sweep`) |
| G13 | Step report and dashboard | Report comment + live notify; database-free dashboard | Run log only |
| G14 | Local conductor | `factory` skill + `bin/factory-up` | None |
| G15 | Automation mode | Workflow templates for an ops repo, per-step tokens | None |
| G16 | New step skills | `intake`, `design`, `harvest`, `merge`, `verify-tests`, `deploy`, `factory` | None; `sweep` still present |
| G17 | Run log outcomes | `handed-on`, `to-human`, `failed`, `timeout`, `lost-claim`, `nothing-to-do`, `agent-missing` | `ok`, `fail`, `timeout`, `agent-missing` |
| G18 | Operative docs | `state-machine.md`, `stages.md`, contract and labels templates describe 1.0 | Describe Phase 0 |

## 3. Conforming

Bootstrap, the git hooks, the git-command guard, secret scanning, skill sync and the agent-adapter interface already match the architecture and stay as they are (C-app §9 item 9). The layer rename (D6) is done.

## 4. Not checked

The first product's workspace lives in its own repository. Its contract v2 migration (tracker settings, all 32 labels, `factory-policy.yaml` and `CODEOWNERS`) is a change for that repository, not this one.
