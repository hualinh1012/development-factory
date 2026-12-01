# Starting shapes

Where the workspace goes, by what recon finds. Say the shape aloud before the interview: it decides questions in Round A.

| Shape | What you find | Where the workspace goes |
|---|---|---|
| Empty | No folder yet, or only code repo URLs | Build it in `products/<product>/` from [the workspace skeleton](../../../templates/workspace-skeleton/): `git init`, then clone each code repo into `repos/<name>` (a local path clones from that path) |
| Single repo | One code repo, which the owner makes its own workspace ([single-repo products](../../../contract/workspace-contract.md#single-repo-products)) | In the repo, with `path: .` in its `repos` entry and no `repos/` folder |
| Code repo in the product folder | `products/<product>/` holds the product's code, with no `.factory/` | Build the workspace in a new folder beside it. Ask before moving the code into `repos/<repo>` and the workspace into its place; until they agree, leave both where they are |
| Existing workspace | A docs repo with its code repos under `repos/`, but no `.factory/` | In that repo, beside its docs |
| Onboarded | `.factory/repos.yaml` exists | Re-map: run only the interview topics that changed, then write, verify and register |
| Old layout | Factory files in the root and `docs/agents/`, no `.factory/` | Show the owner each move [the contract lists](../../../contract/workspace-contract.md#moving-a-workspace-to-factory) for their workspace; move on `factory/onboard` only on their yes |

## Product files the factory overrides

Recon may find product files that tell agents to do what the factory forbids. The factory never edits them ([what the factory writes in a product](../../../contract/workspace-contract.md#what-the-factory-writes-in-a-product)). List each in the map, under "Product rules the factory respects", with what runs do instead, and tell the owner; changing the file is their call. Common ones:

- **Rules only in `CLAUDE.md`:** agents that read `AGENTS.md` miss them. The owner can `git mv CLAUDE.md AGENTS.md` and make `CLAUDE.md` the single line `@AGENTS.md`.
- **`docs/agents/` docs that tell agents to create, label, assign or close tickets:** step runs never do; they end with `result.json`.
- **A stale tracker name in the product's docs:** the map names what `gh repo view` resolves.
