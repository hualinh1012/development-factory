---
name: product-onboard
description: "Onboard a product into the factory by interviewing its owner: map its repos, git flow, workflows and docs into `.factory/` and register it in the product catalog. Use when asked to onboard, add, set up or re-map a product, or to enable or disable one."
---

# Product onboard

First of the product skills: **onboard** → `product-grill` → `product-baseline` → `product-target` → `product-next`. You run as an **interview** with the product's owner in a chat, never as a pipeline step. Onboarding ends with three things:

- a `.factory/` that passes the contract check and maps the product's own docs
- the product registered in `products/catalog.yaml`, enabled or not as the owner chose
- everything committed on a branch the owner can merge

The owner owns everything you create. The product's docs stay the source of truth: `.factory/` links to them and copies nothing. Anything that reaches outside the local tree waits for their yes: moving folders, pushing, opening a PR, creating labels, enabling the product.

## Inputs

One or more code repos (local paths or git URLs), or the name of a product under `products/`, and the owner.

## Steps

### 0. Choose the mode

Run `bin/factory-catalog list` from the factory root.

- **New**: the product isn't there, or has no `.factory/`.
- **Re-map**: it is onboarded. Ask what changed, run only those interview topics, then steps 3–6.
- **Switch only**: the owner just wants it enabled or disabled. Go to step 6.

*Done when* you have said the mode aloud, with what the list showed.

### 1. Recon, read-only

Note each finding with the file it came from:

- the remote and default branch (`gh repo view`; on GitLab `glab repo view`), any long-lived integration branch (`git ls-remote --heads`), and the tracker repo (`gh repo view`, since a renamed repo still answers under its old name). Repos on GitLab: the host is inferred from the URL; a self-hosted domain needs `host: gitlab`
- for a Jira tracker: the site (for example `example.atlassian.net`), the project key (`EX`), the issue type, and the project's labels and workflow statuses (the project's board or a JQL such as `project = EX AND labels is not EMPTY`); the factory's Jira credentials are `FACTORY_JIRA_EMAIL` and `FACTORY_JIRA_API_TOKEN`, GitLab's is `FACTORY_GITLAB_TOKEN`
- the commands the PR-check workflow runs (`.github/workflows/`, `.gitlab-ci.yml`, other CI files), otherwise those in `package.json`, `Makefile`, `pyproject.toml` and the README
- how it deploys and rolls back
- the product's own docs for each map section: branching and release, CONTRIBUTING, PR template, architecture, ADRs, glossary, conventions, `docs/product/`
- areas it owns, and paths whose change is costly (infrastructure state, migrations, auth, pipeline IAM)
- what is already there: `AGENTS.md`, `CLAUDE.md`, `docs/agents/`, the tracker's labels (`gh label list`; on GitLab `glab label list`; for Jira, the JQL above)
- its [starting shape](SHAPES.md), and any [product files the factory overrides](SHAPES.md#product-files-the-factory-overrides)

*Done when* every topic in [the interview](INTERVIEW.md) has a sourced recommendation or "not found".

### 2. Interview

Run [the interview](INTERVIEW.md): Round A (the operating model), then Round B (the map and the boundaries), then the playback.

*Done when* every `repos.yaml` field and every map section has an answer, or is marked "Not mapped yet" with the owner's OK, **and** the owner has confirmed the playback.

### 3. Write `.factory/`

Write for the confirmed playback, and nothing about the factory outside `.factory/` ([the rule](../../../contract/workspace-contract.md#what-the-factory-writes-in-a-product)). When `.factory/` will be committed, write on a branch named `factory/onboard` in any repo that already exists. When it is ignored, ignore it through `.git/info/exclude`, or with one `.gitignore` line when the owner asks for that. For an old layout, show the owner each move and make them only on their yes.

- `repos.yaml` (contract v2), with `tracker.intake`, `close`, `board`, a repo's `host` and `pr.ready` only where the owner chose a value in A3 ([fields](../../../contract/workspace-contract.md#workflow-settings)). Pin `factory_version` to the factory's current tag; if that tag doesn't exist yet, say so in a comment beside it.
- `AGENTS.md`: the **map**, using [the skeleton's sections](../../../templates/workspace-skeleton/.factory/AGENTS.md). Each entry is a link plus at most one line. It lists the [product files the factory overrides](SHAPES.md#product-files-the-factory-overrides).
- `labels.md`: every factory status and size, keeping the tracker's existing names for the same meanings ([skeleton defaults](../../../templates/workspace-skeleton/.factory/labels.md)), and the `Tracker status` column for the statuses the owner wants mirrored.
- `issue-tracker.md`: the commands step runs read tickets with. It says that step runs end with `result.json` and never comment on, create, label, assign or close tickets.
- `factory-policy.yaml`: unchanged from the skeleton. The policy is the maintainer's; record any autonomy the owner asks for as an open question to the maintainer.
- `core.hooksPath` set to the factory's `githooks/` in every code repo.

*Done when* every playback line is written somewhere, and `outside_factory_changes products/<product>` lists nothing the owner didn't approve.

### 4. Verify

Run from the factory root:

- `source bin/lib/contract.sh && validate_workspace products/<product>`, under both zsh and bash. It must print nothing.
- `map_gaps products/<product>`. It must print nothing; every gap is either filled or under "Not mapped yet".
- every repo command. Afterwards restore any tracked file a command changed, and note it for the hand-over.
- `deploy.verify`, once against the live product and once against a failing case, so you've seen it go both ways.

*Done when* all of these pass, and `outside_factory_changes products/<product>` lists nothing the owner didn't approve.

### 5. Labels

With a `github` tracker, show the owner the labels the tracker lacks, and ask before creating any. On their yes, run `trackers/github/adapter --workspace products/<product> ensure-labels`, then count the labels again and report what changed. With a `jira` tracker, Jira creates a label when it is first set, so run `trackers/jira/adapter --workspace products/<product> ensure-labels` to check that no mapped label contains a space.

*Done when* every mapped label exists, or the owner has said no and you have noted it.

### 6. Register and hand over

- Run `bin/factory-catalog enable <product>` or `disable <product> --note "<why>"`, as the owner chose in B8.
- When `.factory/` is committed, commit with hooks on: on `factory/onboard`, or on the default branch of a workspace you created. On the owner's yes, push and open a PR. When SSH has no key, push once over HTTPS: `git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push <https-url> factory/onboard`, leaving the remote as it is.
- End with a checklist of what only the owner can do:
  - merge the PR (or create the workspace's remote and push to it)
  - decide whether to protect `.factory/` with `CODEOWNERS` and branch protection
  - with a `release_branch`:
    - create `branch` from it, and require PRs on both
    - set `target-branch: <branch>` in `.github/dependabot.yml`
    - point `deploy.verify` at the release branch
  - set `FACTORY_SIGNING_KEY` where steps will run, and the `FACTORY_JIRA_*` or `FACTORY_GITLAB_TOKEN` the product's tracker and host need
  - file human tickets for any CI or deploy work agents may not do
  - the "Not mapped yet" list
  - whether the product is enabled, and that `bin/factory-catalog` changes it
  - anything step 4 noted
- Point at `product-grill`.

*Done when* `bin/factory-catalog list` shows the product as the owner chose, and the checklist has been given.
