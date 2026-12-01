# Products

This folder holds the product trees the factory works on, one per product: `products/<product>/` is the product's workspace, and its code repos sit under `repos/<repo>` (or the workspace is the repo itself, for a single-repo product). Everything here except this file and `CLAUDE.md` is local to this machine and git-ignored by the factory. The layers and what each must provide are in the [workspace contract](../contract/workspace-contract.md).

## What the factory works on

`catalog.yaml` here decides it. A product is in scope only when it is onboarded (it has `.factory/repos.yaml`) **and** enabled in the catalog. Anything else is out of scope: read it if asked, change nothing in it, run no step on it.

- `bin/factory-catalog list` shows every product and its flag.
- `bin/factory-catalog enable|disable <product>` changes the flag, on a person's say-so only.

## Working in a product

1. Read the product's map, `.factory/AGENTS.md`. It links to the product's own docs: git flow, workflows, docs and architecture.
2. The product's docs are the source of truth for product facts. Follow its rules where they are stricter than the factory's; the factory's [hard rules](../AGENTS.md#hard-rules) win everywhere else.
3. `.factory/` may be committed or ignored by the product. That is the product's choice, so leave it as it is.

## Adding a product

Use the `product-onboard` skill: it interviews the product's owner, writes `.factory/` and records the product in the catalog.
