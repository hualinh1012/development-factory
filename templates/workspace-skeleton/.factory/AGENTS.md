# <TODO product>: the factory's map

How the factory finds its way around this product. Each entry is a link to the product's own doc plus at most one line; the product's docs are the source of truth, and this map only points at them. Code lives in the repos listed in `repos.yaml`. Replace every `<TODO …>`.

## Source of truth

The product's docs win on product facts. Product rules stricter than the factory's apply; looser ones are ignored, and runs say so. The factory's hard rules always hold.

## Git flow

- Branching and release doc: <TODO link>. In `repos.yaml`: `branch` <TODO>, `release_branch` <TODO or none>.
- Branch names, commit messages, PR rules the product requires: <TODO link, or none>.

## Workflows

- PR checks: <TODO link to the CI workflow>, mirrored in each repo's `commands`.
- Release and deploy: <TODO link>, mirrored in `deploy`.
- Review and approval rules: <TODO link>.

## Docs

- Specs, ADRs, glossary, conventions: <TODO links>.
- Product brief, baseline, target, roadmap: <TODO `docs/product/` or where they live>.

## Architecture

- Architecture docs: <TODO link>.
- Which repo owns what: <TODO link>, mirrored in `owns`.
- Costly or risky areas: <TODO link>, mirrored in `protected`.

## Product rules the factory respects

- The product's own agent and contributor rules: <TODO links to its AGENTS.md, CONTRIBUTING.md>.
- Tightened factory values: <TODO for example "review → fix cycles per PR: 2", or none>.
- Product files the factory overrides: <TODO each product file that tells agents to do what the factory forbids, and what runs do instead, or none>.

## Not mapped yet

Anything the product hasn't decided. Agents ask through the ticket instead of guessing. <TODO list, or nothing>
