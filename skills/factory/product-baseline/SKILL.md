---
name: product-baseline
description: "Investigate a product as it is today (repos, architecture, data, interfaces, build and deploy, tests, security, debt) and write an evidence-backed baseline architecture document in its workspace. Use when asked for the baseline, current state or an assessment of a product."
---

# Product baseline

Third product skill: `product-onboard` → `product-grill` → **baseline** → `product-target` → `product-next`. You describe what *is*, with evidence, so the target design starts from fact. You read code and run read-only commands; you change nothing.

## Process

The baseline is a [versioned documents](../../../skills/_shared/versioned-documents.md); each run writes its next version.

1. **Load** the workspace's map (`.factory/AGENTS.md`) and `AGENTS.md`, the docs the map links to, `.factory/repos.yaml`, the brief's current accepted version if there is one, the baseline's current version if there is one, and every repo's README and docs.
2. **Investigate each repo** (one sub-agent per repo when there are several, each with a fresh context and this section list). Every claim carries evidence: a file path with line, a command and its output, or "not found".
   - **Purpose and boundaries**: what it does, what it owns, who calls it.
   - **Structure**: main modules and how they depend on each other.
   - **Stack**: languages, frameworks and runtimes with versions; notable dependencies and how old they are.
   - **Data**: stores, schemas, migrations, what is personal or secret.
   - **Interfaces**: APIs, events, files and third-party services it uses or exposes.
   - **Build, test and run**: the commands, and whether they pass now (run the test command when it is safe and offline).
   - **Delivery**: CI, environments, deploy and rollback.
   - **Security and operations**: authentication, secret handling, logging, monitoring, backups.
   - **Debt and risks**: each with its evidence and a guess at the cost of leaving it.
3. **Assemble** one picture across repos: a container diagram (Mermaid), the data flows between repos, and the product-level risks.
4. **Compare with the previous baseline**, if any: what changed, which risks are gone, which are new. That decides the version bump.
5. **Check against the brief**: where the product today falls short of the brief's scope, success measures or quality order. These are the first gap candidates for `product-target`.

## Output

The next version of the baseline in `docs/architecture/baseline/` (or where the map's Architecture section says architecture docs live), citing the brief version it checked against: the sections above per repo, then the product-level picture, the shortfalls, and risks numbered `R1…` (stable across versions). Done means every section of every repo is filled with evidence or marked "not found". Show the person the summary, the top five risks and the `Changes from` list; mark it `Accepted` when they agree. Then point at `product-target`.
