---
name: product-onboard
description: "Onboard a product into the factory: turn its code repos into a contract-v2 workspace (repos.yaml, labels, factory policy, CODEOWNERS) that passes the contract check. Use when asked to onboard, add or set up a product."
---

# Product onboard

First of the product skills: **onboard** → `product-grill` → `product-baseline` → `product-target` → `product-next`. You run with a person in a chat, never as a pipeline step. The finished state is a workspace that passes `validate_workspace`, whose every configured command you have run, committed on a branch the person can merge.

The person owns everything you create. Anything that reaches outside the local tree waits for their yes: moving folders, pushing, opening a PR, creating labels.

## Inputs

One or more code repos (local paths or git URLs), and the person. A product that already has a workspace (a `repos.yaml` with `contract_version`) skips to step 6 and fixes whatever its check reports.

## Process

1. **Name it.** One short kebab-case name serves as the product name, the workspace folder `products/<product>/` and, for a single repo, the repo itself. Compare the name the person gives with the folder, the git remote and what the product calls itself in its README. When they differ, recommend the repo's name in step 3, because any other name means renaming the repo and the folder.
2. **Read each code repo**, read-only, and note each finding with the file it came from:
   - the remote and default branch (`gh repo view`), any long-lived integration branch such as `develop` (`git ls-remote --heads`), and the tracker repo, checked with `gh repo view` because a renamed repo still answers under its old name
   - the commands its PR-check workflow runs (`.github/workflows/`, other CI files), otherwise those in `package.json`, `Makefile`, `pyproject.toml` and the README
   - how it deploys (CI/CD, a pipeline behind an approval, by hand, not yet) and how it rolls back
   - areas it owns (folders, docs), and paths whose change is costly (infrastructure state, migrations, auth, pipeline IAM)
   - what is already there: `AGENTS.md`, `CLAUDE.md`, `docs/agents/`, the tracker's labels (`gh label list`)
   - its **starting shape** (see [Starting shapes](#starting-shapes))
3. **Ask the operating model.** Use the `grilling` round format: number every question, give your recommendation and the doc it comes from, and say in one line what the answer changes in the pipeline ([What each field changes](#what-each-field-changes)). Ask:
   - one repo or several, and, for one repo, whether it should be its own workspace
   - where tickets live
   - who deploys and how, and the **branch model**: one branch (PRs into the default branch, deploy from it), or batched releases (PRs into an integration branch such as `develop`, a person merges it into `main` and deploys). Recommend one branch unless the person deploys in batches ([Branches](../../../contract/workspace-contract.md#branches))
   - how much agents may touch: infra, CI, content, migrations

   Recommend protected paths only after you have the answer to that last question.
4. **Ask the details** that follow from the operating model: each repo's commands, `protected` and (several repos only) `owns`; the `deploy` fields ([Deploys](#deploys)); the factory maintainer's handle for `CODEOWNERS`; the name if step 1 found a mismatch; anything step 2 couldn't settle. When the product's docs already answered the operating model, ask steps 3 and 4 as one round.
5. **Write the workspace** for the product's starting shape, on a branch named `factory/onboard` in any repo that already exists:
   - `repos.yaml` (contract v2) from your findings and the answers. Pin `factory_version` to the factory's current tag; if that tag doesn't exist yet, say so in a comment beside it.
   - `docs/agents/triage-labels.md`: every factory status and size, keeping the tracker's existing label names for the same meanings (the [skeleton's table](../../../templates/workspace-skeleton/docs/agents/triage-labels.md) has the defaults).
   - `docs/agents/issue-tracker.md`: the read and comment commands for step runs at the top, saying that step runs end with `result.json` and never create, label, assign or close tickets. Move any existing commands that create, label or close under a heading for people and interactive sessions.
   - `factory-policy.yaml` unchanged from the skeleton (a person merges and deploys), and `CODEOWNERS` with the maintainer's handle. The policy is the maintainer's: record any autonomy the person asks for as an open question for them.
   - `AGENTS.md`: the product's context and where its docs live, plus a short factory section; `CLAUDE.md` is the single line `@AGENTS.md`.
   - `core.hooksPath` set to the factory's `githooks/` in every code repo.
6. **Run what you configured.** Done means all of these pass and `git status` shows only your files:
   - `source bin/lib/contract.sh && validate_workspace products/<product>` from the factory root, under both zsh and bash, printing nothing
   - every repo command; afterwards restore any tracked file it changed (lock files, generated code) and note it for the hand-over
   - `deploy.verify`, once against the live product and once against a failing case (for example the same query on a failed run), so you've seen it go both ways
7. **Labels.** With a `github` tracker, show the person the labels the tracker lacks and ask before creating any. On their yes, run `trackers/github/adapter --workspace products/<product> ensure-labels`, then count the tracker's labels again to report what changed.
8. **Hand over.**
   - Commit with hooks on: on `factory/onboard`, or on the default branch of a workspace you created.
   - On the person's yes, push and open a PR. When SSH has no key, push once over HTTPS with `git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push <https-url> factory/onboard`, leaving the remote as it is.
   - End with a checklist of what only the person can do: merge the PR (or create the workspace's remote and push it), protect `factory-policy.yaml` with branch protection, and, with a `release_branch`: create `branch` from it, require PRs on both, set `target-branch: <branch>` in `.github/dependabot.yml` so dependency PRs don't land on the release branch, and point `deploy.verify` at the release branch, set `FACTORY_SIGNING_KEY` where steps will run, and file human tickets for any CI or deploy work agents may not do. Add anything step 6 noted.
   - Point at `product-grill`.

## Starting shapes

| Shape | What you find | Where the workspace goes |
|---|---|---|
| Empty | No folder yet, or only code repo URLs | Build it in `products/<product>/` from [the workspace skeleton](../../../templates/workspace-skeleton/): `git init`, then clone each code repo into `repos/<name>` (a local path clones from that path) |
| Single repo | One code repo, which the person makes its own workspace ([single-repo products](../../../contract/workspace-contract.md#single-repo-products)) | In the repo, with `path: .` in its `repos` entry and no `repos/` folder |
| Code repo in the product folder | `products/<product>/` holds the product's code, with no `repos.yaml` | Build the workspace in a new folder beside it. Ask before moving the code into `repos/<repo>` and the workspace into its place; until they agree, leave both where they are |
| Existing workspace | A docs repo with its code repos under `repos/`, but no `repos.yaml` | In that repo, keeping its docs, and its `.gitignore` if it already ignores `/repos/*` |

A repo with `CLAUDE.md` and no `AGENTS.md`: `git mv CLAUDE.md AGENTS.md`, keeping the content and history, then write `@AGENTS.md` as the new `CLAUDE.md`. Area `CLAUDE.md` files in subfolders stay where they are.

## What each field changes

Say this to the person in their words when you ask:

| Field | What it changes |
|---|---|
| `tracker` | Where the factory reads tickets and sets their status labels |
| `commands.test`, `commands.lint` | What implement and review runs (L5, L6) must pass before a PR goes up |
| `commands.e2e` | What L9 runs after merge (it runs `test` if this is unset) |
| `branch` | Where agents branch from, which branch their PRs target, and what L8 merges into and L9 tests |
| `release_branch` | Batched releases only: the branch the product deploys from. Only a person reaches it, by merging `branch` into it |
| `owns` | Which repo triage sends a ticket to. Irrelevant with one repo; skip it |
| `protected` | Paths agents can never edit, even when a ticket asks for it: a ticket that needs them goes to `ready-for-human`. CI config and the workspace files are already protected for every product |
| `deploy.command` | The factory deploys a batch itself, only under a `factory` policy for L10 |
| `deploy.verify` | After a ticket is `deployed` (by the factory or by a person), L10 runs it: pass → `done`; fail → `rollback` if set, an incident ticket and `deploy-failed`. Without it, every deployed ticket ends in `needs-human` |
| `deploy.rollback` | Run when verify fails |

## Deploys

`deploy` is a block in `repos.yaml` holding shell commands that run from the workspace root. It is not a label. Pick by how the product deploys today:

- **CI/CD or a pipeline behind a person's approval** (most products): set only `deploy.verify`. Check that the deploy run succeeded (`gh run list --workflow <deploy workflow> --branch <default> -L 1 --json status,conclusion`), and add a cheap health check of the live product (`curl -fsS <url>`). Leave rollback to the person when it means choosing a commit and approving it.
- **A command the factory could run**: set `command`, `verify` and `rollback`. They only run if the maintainer's policy sets L10 to `factory`.
- **Not deployed yet**: leave out `deploy`, and say in the hand-over that tickets will stop at `needs-human` until a verify exists.

Commands for repos with no code yet come from the product's conventions doc. Mark them in a comment as pending scaffolding, and suggest that the first tickets scaffold each repo.
