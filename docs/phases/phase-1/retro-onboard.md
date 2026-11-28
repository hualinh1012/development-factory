# Retro: onboarding the first three products

**Date:** 2026-11-28 · **Skill:** `product-onboard` · **Factory:** `phase1-build` at `770304d`

The first three products onboarded with `product-onboard`:

| Shape | Topology | State of the code | Deploys |
|---|---|---|---|
| A | One repo, its own workspace | Live | CI/CD, no rollback |
| B | Nine repos under an existing workspace repo | Designed, not scaffolded | CodePipeline behind a manual approval |
| C | One repo, its own workspace | Live, with PR checks | GitHub Actions approval starts CodePipeline |

All three now pass the contract check, and their trackers carry every factory label. Each onboarding is committed on a `factory/onboard` branch for its owner to merge. The person also changed the factory in the middle of the work, adding single-repo products and fixing the contract check under zsh.

## What we did well

- **Reading before asking.** Each round of questions came from facts in the repo: remotes, `package.json` scripts, the CI and deploy workflows, the infra layout, and the existing labels. Each finding named its source file, so every recommendation could be traced.
- **Questions with a recommendation.** Every question was numbered and came with a recommended answer. On the second and third products the person accepted almost every recommendation. The third had one round with one change.
- **Nothing outward without a yes.** We moved no folders and pushed nothing, and the person approved every label before it was created. The onboarding was committed on `factory/onboard` and opened as a PR only when the person asked.
- **Checking that the checks work.**
  - Running the contract check exposed a factory bug: under zsh it passed even when files were missing.
  - Running it against a folder that isn't a workspace showed that it does report problems.
  - On the third product, running each repo command and `deploy.verify` showed the commands work, and showed the verify fails when it should.
- **Learning between products.** Each onboarding started from the last one's retro. The second product's questions explained what each field changes, and the third took its recommendations from the product's own docs. The third onboarding also closed a gap the first two had left open (the deploy check, below).
- **Keeping what was there.** Existing label names, `docs/agents/` files, `AGENTS.md` content and git history were all kept, and the factory's needs were added on top.

## What we should continue

- **Run the round in the grilling format.** Number each question, give a recommendation, and say what the field changes in the pipeline.
- **Take recommendations from the product's own docs and CI**, citing the file: architecture docs, conventions, the PR-check workflow.
- **Put the work on `factory/onboard`, commit with hooks on, and push or create anything only on a yes.**
- **Run what we configure before handing over:**
  - the contract check, under both zsh and bash
  - every repo command, then `git status`
  - the verify command, run both ways (a passing case and a failing case)
- **Copy commands from the PR-check workflow** when the repo has one, so the factory holds work to the same bar as people.
- **Use `deploy.verify` for products that deploy with CI/CD:**
  - check the deploy run's conclusion and do a cheap health check of the live site
  - leave out `deploy.command`
  - a person deploys, and the factory verifies and closes the ticket
- **Write a short retro after each onboarding** and fold it into the skill.

## What should be improved

### The onboard skill

| What happened | Change |
|---|---|
| We recommended protected paths before learning how much agents may touch, and the person rejected them twice. The questions never said that `protected` blocks agents completely, even when a ticket asks | Ask about the operating model first: topology, tracker, who deploys and how, and how much agents may touch (infra, CI, content). Explain that `protected` cannot be unlocked by a ticket |
| One long round full of factory jargon (`owns`, `protected`, verify) on the first product | Explain each field in one line. Skip what doesn't apply: `owns` for one repo, `deploy.command` for CI/CD products. Use two rounds only when the docs don't already answer the operating model |
| The skill names an empty folder and a code repo as starting points, but not an existing workspace repo, or a repo whose rules live only in `CLAUDE.md` | Name the starting shapes and what to do for each: add the factory files on `factory/onboard`; for a `CLAUDE.md`-only repo, `git mv` it to `AGENTS.md` and make `CLAUDE.md` the line `@AGENTS.md` |
| The existing `docs/agents/` files tell agents to create, label and close issues, which breaks the factory's hard rules. We only added a note on top | Bring those files into line: remove or fence off the conflicting instructions |
| A stale tracker name in `AGENTS.md`, and a product name that didn't match its repo or folder | Check that the tracker repo resolves (`gh repo view`). Settle the name against the folder and remote |
| Repos with no code yet got planned commands that will fail until scaffolded | Mark those commands as pending, and suggest that the first tickets be the scaffolding ones |
| `repos.yaml` commands left the tree dirty (Terraform lock-file checksums on a Mac) | Run each command, check `git status`, and restore anything it changed |
| Pushing over SSH failed on a machine with no key | Push over HTTPS through `gh` when SSH isn't set up |
| No checklist at hand-over | End with what the person still has to do: merge the PR, protect `factory-policy.yaml` with branch protection, set `FACTORY_SIGNING_KEY`, and file human tickets for CI/CD the agents may not write |

### The factory

| What happened | Change |
|---|---|
| `factory_version: v0.2.0` was pinned three times, and the tag still doesn't exist | Tag `v0.2.0` |
| The verify passes only if the *latest* deploy run succeeded. One failed run left as the latest blocks every check after it | Give `deploy.verify` the merged commit's SHA (for example `FACTORY_DEPLOY_SHA`) so it checks that commit's run |
| The first two products end every ticket in `needs-human` after `deployed` | Give them a `deploy.verify` the way the third has one |
| Agents may never edit CI config, but two products need CI workflows built | Decide how a product gets its CI built: human-only tickets, or an exception the maintainer approves |
| `test` and `lint` each run `npm ci` for every package | Add an optional `setup` command, run once per run |
| Commands can leave the tree dirty during step runs | Fail the run, or clean the tree, when a command changes tracked files |
| The contract check doesn't look at hooks, the tracker or labels | Check `core.hooksPath`, that `tracker.repo` exists, and that every mapped label exists, possibly in a separate `doctor` command since it needs the network |
| `ensure-labels` prints every mapped label, not what it changed | Report which labels it created and which already existed |
