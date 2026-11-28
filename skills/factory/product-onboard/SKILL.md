---
name: product-onboard
description: "Onboard a product into the factory: turn its code repos into a contract-v2 workspace (repos.yaml, labels, factory policy, CODEOWNERS) that passes the contract check. Use when asked to onboard, add or set up a product."
---

# Product onboard

First of the product skills: **onboard** → `product-grill` → `product-baseline` → `product-target` → `product-next`. You run with a person in a chat, never as a pipeline step. The finished state is a workspace that passes `validate_workspace` and a product tree under `products/` the step worker can run on.

## Inputs

One or more code repos (local paths or git URLs), and the person. A product that already has a workspace (a `repos.yaml` with `contract_version`) skips to step 6 and fixes whatever its check reports.

## Process

1. **Name it.** One short kebab-case name serves as the product name, the workspace repo name and its folder, `products/<product>/`.
2. **Read each code repo** read-only: the git remote and default branch; build, test, lint and end-to-end commands from `package.json`, `Makefile`, `pyproject.toml`, CI files and the README; what each repo owns (areas, from folders and docs); paths an agent must never touch (migrations, infrastructure state, auth, CI). Write down each finding with the file it came from.
3. **Ask one round**, every question numbered with your recommended answer (the `grilling` round format): whether a one-repo product should be its own workspace, the tracker (`github` with its `owner/name`, or `local` for a dry run), each repo's `owns` and `protected`, deploy, verify and rollback commands if the product has a pipeline, the factory maintainer's handle for `CODEOWNERS`, and anything step 2 couldn't settle.
4. **Single repo or workspace.** A product with one code repo may be its own workspace ([single-repo products](../../../contract/workspace-contract.md#single-repo-products)): write the files below into that repo on a branch named `factory/onboard`, give its `repos` entry `path: .`, skip the `repos/` clone, and keep the repo's existing `AGENTS.md` and `CLAUDE.md` content, adding a factory note. Otherwise:
5. **Build the workspace** from [the workspace skeleton](../../../templates/workspace-skeleton/) in `products/<product>/`. If that folder already holds the product's code repo (no `repos.yaml`), build the workspace in a new folder beside it, then ask the person before moving the code repo into `repos/<repo>` and the workspace into its place; until they agree, leave both where they are. The workspace holds:
   - `repos.yaml` (contract v2) from your findings and the answers; pin `factory_version` to the factory's current tag ([contract](../../../contract/workspace-contract.md)).
   - `docs/agents/triage-labels.md`: keep the factory defaults unless the tracker already uses other labels for the same meaning.
   - `docs/agents/issue-tracker.md`: the read and comment commands for this tracker.
   - `factory-policy.yaml` unchanged from the skeleton (merge and deploy by a person), and `CODEOWNERS` with the maintainer's handle. The policy is the maintainer's; record any autonomy the person asks for as an open question for them, never as an edit.
   - `AGENTS.md`: two paragraphs of product context and where the product's docs live; `CLAUDE.md` is `@AGENTS.md`.
   - `git init`, then clone each code repo into `repos/<name>` (a local path clones from that path) and set `core.hooksPath` to the factory's `githooks/` in each.
6. **Check.** `source bin/lib/contract.sh && validate_workspace products/<product>` from the factory root. Fix every line it prints; done means it prints nothing.
7. **Labels.** With a `github` tracker, show the person the label list and ask before creating anything; on their yes, `trackers/github/adapter --workspace products/<product> ensure-labels`.
8. **Hand over.** Commit the workspace on its default branch (a new repo), or on `factory/onboard` in a single-repo product. Tell the person what's left that only they can do: create the workspace's remote and push it, protect `factory-policy.yaml` with branch protection, and set `FACTORY_SIGNING_KEY` where steps will run. Then point at `product-grill`.

The person owns everything you created; nothing here enters the pipeline until they push it.
