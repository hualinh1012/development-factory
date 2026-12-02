# Build log: architecture 1.0

**Date:** 2026-11-28 · **Branch:** `phase1-build` · Follows the [conformance review before the build](conformance-review-before-build.md); each row closes one of its gaps (G) or defects (A).

## Where each component lives

| Component (C-app §2) | Files | Closes | Tests |
|---|---|---|---|
| Step definitions | `workflows/steps.yaml`, `workflows/steps.md` | G1, A9 | `docs.test.sh` |
| Tracker adapters | `bin/lib/factory/trackers/{base,github,local}.py`, `trackers/{github,local}/adapter`, `bin/lib/factory/tracker_cli.py` | G2, A4, A5, A6 | `pipeline.test.sh` (claim under contention, transitions, fingerprints) |
| Step worker | `bin/factory-step`, `bin/lib/factory/worker.py` | G3, G4, G9, G10, A7, A8, A10, A11 | `pipeline.test.sh` |
| Markers and signatures | `bin/lib/factory/markers.py` | A2, A3, A10 | `architecture-1.0.test.sh` |
| Reporter and run log | `bin/lib/factory/report.py` | G13, G17, A1, A12 | `pipeline.test.sh` |
| Supervisor | `bin/factory-supervise`, `bin/lib/factory/supervisor.py` | G12, A14 | `pipeline.test.sh` |
| Git host (L8, supervisor) | `bin/lib/factory/githost.py` | A2 | `pipeline.test.sh` (fake `gh`) |
| Launcher | `bin/factory-run` (`--step`, `--run`, `--tier`, `--context-only`) | G11 | `factory-run.test.sh` |
| Agent adapters | `adapters/*/profile.sh`, `adapters/*/models.yaml` | G10 | `factory-run.test.sh`, `review-fixes.test.sh` |
| Guards | `guards/check-git-command` (labels, close), `guards/check-protected-path` (policy, CODEOWNERS, CI, read-only steps) | G6, G7, A11 | `architecture-1.0.test.sh` |
| Contract v2 | `bin/lib/contract.sh`, `contract/workspace-contract.md`, `templates/workspace-skeleton/`, `templates/repos.yaml` | G8 | `architecture-1.0.test.sh`, `bootstrap.test.sh` |
| Product policy | `bin/lib/factory/config.py` (`Policy`) | G9 | `architecture-1.0.test.sh`, `pipeline.test.sh` |
| Skills | `skills/factory/{intake,design,harvest,merge,verify-tests,deploy,factory}`, factory rules in `triage`, `implement`, `code-review`, `feedback`, the shared preamble; `sweep` removed | G4, G5, G16 | `skills.test.sh` |
| Local mode | `factory` skill, `bin/factory-up`, `factory-step claim\|complete\|release` | G14 | `pipeline.test.sh` |
| Automation mode | `bin/factory-ops-render`, `templates/factory-ops/` | G15 | `architecture-1.0.test.sh` |
| Dashboard | `dashboard/app.py`, `dashboard/Dockerfile`, `bin/factory-dashboard` | G13 | `pipeline.test.sh`, `architecture-1.0.test.sh` |
| Operative docs | `workflows/state-machine.md`, `workflows/limits.md`, `AGENTS.md`, `README.md`, `adapters/README.md` | G18 | `docs.test.sh` |

## Verified, and how

All of it runs in `bash tests/run.sh` against the local tracker, fake agent CLIs and a fake `gh`, with no network. The full front of the pipeline (L1 → L4), every script step (L1, L8, L9, L10), the conductor's claim and complete, the supervisor's five jobs and the dashboard's report API run end to end.

## Still open

| Item | Why open | Next |
|---|---|---|
| GitHub tracker and git host against real GitHub | Used in three chat-mode rounds: listing, claims, labels, comments, ticket creation, PR reads and verdicts work. Factory-mode merge has not run | First product with `L8: factory` |
| Automation workflows on GitHub Actions | Rendered and parsed, never run | First run from a real ops repo; check the App-token permission names |
| Codex adapter | Never run: network in the sandbox, `--add-dir` under `--sandbox read-only`, model names in `models.yaml`, usage and cost from its output | First Codex run |
| Low divergences R5–R10 | Listed in the [review after the build](conformance-review-after-build.md) | As each becomes relevant |
| L1 agent fallback for fuzzy duplicates | The `intake` skill exists; the worker only runs the exact-duplicate script | Add when duplicate tickets show up in metrics |
| CI-fix attempts per push (BR-6) | Not counted on their own; L5 requests changes on red checks, so they count as review cycles | Count when L6 starts fixing CI without a review |
| Dashboard login | One shared basic-auth login, not SSO; closed tickets are known only from reports received since start | SSO when more than one team uses it |
| Dashboard deployment | The image builds; where it runs is each organisation's choice | Add the host's deploy step in the ops repo |
| Jira tracker and GitLab host against the real services | Built and tested against fakes only ([design](../gitlab-jira/design.md)); the Jira marker round-trip spike and `glab` flags are unchecked on the real services | First product on Jira or GitLab |
| Products on the `.factory/` layout | Three products are onboarded on the layout before it | [Move each](../../../contract/workspace-contract.md#moving-a-workspace-to-factory) |
