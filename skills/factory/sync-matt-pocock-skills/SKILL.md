---
name: sync-matt-pocock-skills
description: "Bring upstream changes from mattpocock/skills into the factory's own skill copies with a 3-way merge, keeping factory edits, and open a PR for human review."
disable-model-invocation: true
---

# Sync Matt Pocock skills

The factory owns its copies of the skills it adopted from [mattpocock/skills](https://github.com/mattpocock/skills). `skills.lock.yaml` records, for every skill, which upstream path(s) it came from and at which commit. This skill brings in upstream changes without losing the factory's edits. Run it by hand, in the factory repo.

## Process

1. **Branch.** In the factory repo (`git rev-parse --show-toplevel`), start from an up-to-date default branch and create `sync/mattpocock-<short upstream sha>`.
2. **Dry run.** Run `bin/sync-upstream-skills merge --upstream mattpocock` (default ref: upstream `HEAD`; pass `--ref <sha or tag>` to pin). Show the user the report grouped by status:
   - `unchanged`: nothing to do
   - `ours-only`: factory edits only; kept as they are
   - `upstream-only` and `merged-clean`: will be applied
   - `conflict`: both sides changed the same lines
   - `missing-local`: the factory deleted the skill but it's still locked
   - `missing-upstream`: upstream removed or moved it
   - per file, `added-upstream` (will be added) and `removed-upstream` (kept; never deleted automatically)
3. **Apply.** Run the same command with `--apply`. It writes merges, adds new upstream files, and moves the locked commit forward for every skill that isn't in conflict or missing.
4. **Resolve conflicts.** For each `conflict` file, resolve the `<<<<<<< factory` / `>>>>>>> upstream` markers. Keep the factory's intent (its `## Factory rules` sections and adaptations) and take upstream's improvements around it. Then move that skill's `commit` in `skills.lock.yaml` to the new upstream sha by hand. List every resolution and your reasoning for the PR.
5. **New and removed skills.** Run `bin/sync-upstream-skills new --upstream mattpocock`. For each new upstream skill, ask the user whether to adopt it; on a yes, run `bin/sync-upstream-skills import --upstream mattpocock --path <path> --as <name>`. For `missing-local` and `missing-upstream` skills, ask whether to detach them (set `sources: []` in the lockfile, so the factory keeps its copy and stops syncing it) or delete them.
6. **Check.** Run `tests/run.sh` (and `NETWORK_TESTS=1 tests/run.sh tests/skills.test.sh`). Fix anything that fails, especially the genericity test: no product names in the factory.
7. **Open a PR** to the factory. The body holds the sync report, the conflict resolutions, adoptions and detachments, and the upstream compare link (`https://github.com/mattpocock/skills/compare/<old>...<new>`). Factory rule changes are a human checkpoint. **Never merge the PR yourself.**

## Notes

- Mixing: a skill may list several `sources`; files are merged per relative path, and the first source wins on a name clash.
- Factory-only skills have `sources: []` and are never touched by sync.
- The engine is generic: another upstream can be added under `upstreams:` in the lockfile and synced the same way.
