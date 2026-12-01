# Starting shapes

Where the workspace goes, by what recon finds. Say the shape aloud before the interview: it decides questions in Round A.

| Shape | What you find | Where the workspace goes |
|---|---|---|
| Empty | No folder yet, or only code repo URLs | Build it in `products/<product>/` from [the workspace skeleton](../../../templates/workspace-skeleton/): `git init`, then clone each code repo into `repos/<name>` (a local path clones from that path) |
| Single repo | One code repo, which the owner makes its own workspace ([single-repo products](../../../contract/workspace-contract.md#single-repo-products)) | In the repo, with `path: .` in its `repos` entry and no `repos/` folder |
| Code repo in the product folder | `products/<product>/` holds the product's code, with no `.factory/` | Build the workspace in a new folder beside it. Ask before moving the code into `repos/<repo>` and the workspace into its place; until they agree, leave both where they are |
| Existing workspace | A docs repo with its code repos under `repos/`, but no `.factory/` | In that repo, beside its docs |
| Onboarded | `.factory/repos.yaml` exists | Re-map: run only the interview topics that changed, then write, verify and register |
| Old layout | Factory files in the root and `docs/agents/`, no `.factory/` | Move it as [the contract says](../../../contract/workspace-contract.md#moving-a-workspace-to-factory), on `factory/onboard` |

## Product files that fight the factory

Recon may find product files that tell agents to do what the factory forbids. Fixing them is outside `.factory/`, so each fix needs the owner's yes and goes on `factory/onboard`:

- **Rules only in `CLAUDE.md`:** `git mv CLAUDE.md AGENTS.md`, then make `CLAUDE.md` the single line `@AGENTS.md`, so every agent reads the same rules.
- **`docs/agents/` docs that tell agents to create, label, assign or close tickets:** fence those instructions off as "for people, not factory runs", or remove them. A note on top isn't enough.
- **A stale tracker name in the product's docs:** fix it to what `gh repo view` resolves.
