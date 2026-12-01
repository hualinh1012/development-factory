# Optimize log

**Branch:** `phase1-optimize`, from `v0.1.0` plus the version pin. Issue numbers are this repository's.

| Issue | What changed | Where | Verified by |
|---|---|---|---|
| 3 | A product's factory files live in `.factory/` | `guards/lib/common.py`, `bin/lib/contract.sh`, the contract | `workspace-layout.test.sh`; migration tried on copies of three products |
| 5 | Chat mode runs steps through the launcher | `factory` skill, `adapters/claude/profile.sh` | `factory-run.test.sh`. A live refused command: not yet |
| 6 | PRs made by people | `worker.py` (`before_review`, `find_prs`, `prs_route`), `githost.py` (`linked_prs`) | `people.test.sh`; link finding read-only on real tickets |
| 7 | Bot token, marked comments | `identity.py`, `worker.py` | `people.test.sh`. A real bot account: not yet |
| 8 | Closed and reopened tickets | `supervisor.py` (`closed_by_people`), trackers | `people.test.sh` |
| 9 | Signing key setup and rotation | `identity.py`, `markers.py`, [D §3](../../architecture/D-technology-architecture.md#signing-key) | `signing.test.sh` |
| 10 | Skills and run context for unattended runs | skills, `workflows/steps.md`, `bin/factory-run` | `people.test.sh`, `skills.test.sh`, the upstream sync dry run |
| 11 | These docs | `docs/` | `docs.test.sh` |
| 12 | CI | `.github/workflows/ci.yml` | The suite without any git configuration, on macOS. A run on GitHub, and Linux: not yet |
| - | Onboarding as an interview; product catalog; `.factory/AGENTS.md` as the product map; committed `products/AGENTS.md` | `product-onboard` (SKILL, INTERVIEW, SHAPES, DEPLOYS), `catalog.py`, `bin/factory-catalog`, `config.py`, `contract.sh` (`product_enabled`, `map_gaps`), `factory-up`, `factory-run`, the contract | `catalog.test.sh`. A live onboarding in the new interview: not yet |

## Still open

| Item | Next |
|---|---|
| Existing products are off until enabled: the catalog is opt-in | `bin/factory-catalog enable <product>` once per product; re-map each `.factory/AGENTS.md` with `product-onboard` |
| 4: a full round on the new code | Needs an agent CLI login, the product on `.factory/`, and the owner's go-ahead |
| Products on the old layout are not onboarded for this version | Move each by its owner's PR before they run on it |
| A repeated failure of the agent CLI itself (such as an expired login) counts as a failed attempt | Give it its own outcome that doesn't use up attempts |
