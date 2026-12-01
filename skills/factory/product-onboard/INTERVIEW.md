# The onboarding interview

Two rounds of numbered questions in the `grilling` format. Each question carries:

- your **recommendation**, with the file recon took it from (`.github/workflows/ci.yml`, `docs/architecture.md`, …), or "no source, a default"
- in one line, **what the answer changes** in the pipeline ([fields](DEPLOYS.md#what-each-field-changes))

Ask about how the owner *wants* the factory to work with the product, not only what the repo shows. When recon already settles a question, state the answer and its source as a numbered line and ask the owner to confirm or correct it; don't re-ask it open. When the product's docs already answer all of Round A, run both rounds as one.

## Round A: the operating model

Ask these first. Round B's recommendations depend on them.

| # | Topic | Ask | Recommend from |
|---|---|---|---|
| A1 | Name | The product's short kebab-case name: the folder under `products/`, the catalog key and `product` in `repos.yaml` | The repo's name, when the folder, remote and README disagree; any other name means renaming the repo and folder |
| A2 | Topology | One repo or several; for one repo, whether it is its own workspace | [Starting shapes](SHAPES.md) |
| A3 | Tracker and ticket flow | Where tickets live (GitHub issues, Jira, local), and how tickets move: which tickets the factory takes (`tracker.intake`, a filter clause; Jira site and project key), which tracker status each factory status should set (the `Tracker status` column of `labels.md`; none by default), who closes tickets (`tracker.close`: the factory, or a person) and who un-drafts factory PRs (`pr.ready`: the factory, or a person) | The repo's issues, unless the docs name another tracker; check it with `gh repo view` or `glab repo view`. For Jira, the project's workflow. Flow: none found, defaults (every open ticket, no mirror, factory closes, factory un-drafts) |
| A4 | Git flow | The branch model: one branch (PRs into the default branch, deploy from it), or batched releases (PRs into an integration branch such as `develop`, a person merges into `main` and deploys). Branch-name, commit-message and PR rules the factory must follow | The product's branching or CONTRIBUTING doc; else one branch ([Branches](../../../contract/workspace-contract.md#branches)) |
| A5 | Deploys | Who deploys, how, and how a deploy is rolled back | The deploy workflow or pipeline; [Deploys](DEPLOYS.md#deploys) |
| A6 | Agent reach | How much agents may touch: infra, CI, content, migrations, auth | The architecture doc's risky areas. Say that `protected` cannot be unlocked by a ticket |

## Round B: the map and the boundaries

| # | Topic | Ask | Recommend from |
|---|---|---|---|
| B1 | Source of truth | For each map section (git flow, workflows, docs, architecture, product rules), which doc is the truth | The docs recon found, one link per section; "Not mapped yet" where there is none |
| B2 | Product rules | Rules the product holds agents to that the factory must respect, and any factory value it tightens (for example "review → fix cycles per PR: 2") | The product's `AGENTS.md`, `CONTRIBUTING.md`, PR template. A looser value is ignored; say so |
| B3 | Commands | Each repo's `test`, `lint`, `e2e` | The PR-check workflow first, so the factory meets the same bar as people; then `package.json`, `Makefile`, `pyproject.toml`, the README |
| B4 | Protected | Paths agents may never edit, and `owns` when there are several repos | Only after A6: infrastructure state, migrations, auth, pipeline IAM |
| B5 | Deploy fields | `deploy.verify`, and `command`/`rollback` only if the factory may deploy | [Deploys](DEPLOYS.md#deploys) |
| B6 | `.factory/` in git | Committed (shared, reviewed by PR) or ignored (this machine only) | Committed, unless the owner keeps factory files out of the product. Either way is the product's choice |
| B7 | Product files | Confirm the [product files the factory overrides](SHAPES.md#product-files-the-factory-overrides), which the map lists; the factory never edits them | Only when recon found one |
| B8 | Enable now | Whether the factory starts working on the product as soon as onboarding is done | Off until labels exist and the owner has read the map; on when they say so |

## The playback

After the last answer, show one screen:

- name, shape, tracker, git flow → `branch`/`release_branch`
- per repo: commands, `protected`, `owns`
- `deploy`, the map's links per section, the "Not mapped yet" list
- `.factory/` committed or ignored, product files to change, enabled or not

Write nothing until the owner confirms it. A correction updates the playback, and they confirm again.
