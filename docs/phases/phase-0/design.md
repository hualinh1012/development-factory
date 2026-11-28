# Factory Phase 0: Scaffold — Design

**Date:** 2026-11-27
**Status:** Approved 2026-11-27 · Built on branch `phase0-scaffold`. The target architecture in [docs/architecture](../../architecture/README.md) supersedes this design wherever they differ.
**Parent spec:** [`software-factory-spec.md`](../../archive/software-factory-spec.md) (§9 Phase 0)
**First product:** `hold-or-fold` (`products/hold-or-fold-workspace`)

## 1. Intent

Build the L1 factory so one repo can drive AI delivery for **many products**, while **respecting what each product's L2 workspace already defines** (its tracker, label names, repos, docs and governance). Phase 0 ends when one agent session, started in an L3 repo of hold-or-fold, loads all three layers correctly.

## 2. Goals, non-goals, anti-goals

**Goals**
- A generic factory repo (this repo): guardrails, process, stage skills, templates, bootstrap.
- A **workspace contract**: the short list of files every product workspace must provide, which the factory reads instead of hard-coding product facts.
- hold-or-fold-workspace made contract-compliant (one PR to that repo).
- A bootstrap that rebuilds the full tree from nothing (spec §7).
- Mechanical guardrails that work no matter which directory the agent runs in.

**Non-goals (later phases)**
- Event triggers (GitHub Actions, Claude routines, tracker webhooks). Phase 0 skills are invoked by hand.
- Metrics dashboard, nightly sweep schedule, bot identity / GitHub App, branch protection setup on the 9 repos.
- Worktrees for parallel agents.

**Anti-goals (failure even if it "works")**
- Any `hold-or-fold`, poker, Go/React or GitHub-Issues-specific term inside the factory (genericity test, spec §3.4).
- The factory restating a product fact that the workspace already owns (labels, tracker commands, repo list). It links; it never copies.
- A workspace able to loosen a factory guardrail.

## 3. Decisions made with the user

| Decision | Choice |
|---|---|
| Factory repo | This repo (`development-factory`) is L1 |
| Product location | `products/<product>-workspace/`, one folder per product (replaces the spec's single `workspace/`) |
| Repo list | `repos.yaml` in the workspace is the single machine-readable list; `repos/README.md` keeps purposes and points to it |
| How the factory reads product facts | **Approach A: workspace contract** (below) |
| Agent eligibility | `ready-for-agent` is the gate; no separate `agent-ok` label |
| Skill set | The factory's skills start as its own copy of [mattpocock/skills](https://github.com/mattpocock/skills). No runtime dependency on upstream; content may diverge or mix |
| Upstream sync | A `sync-matt-pocock-skills` skill using a lockfile and a 3-way merge (§8.5) |
| Target agents | **Any coding agent** (Claude Code, Codex, Grok, …), not only Claude Code. `AGENTS.md` is the instruction file at every layer, as in L2; `CLAUDE.md` is only a one-line `@AGENTS.md` shim |

## 4. Approaches considered (how the factory reads L2)

- **A. Workspace contract — chosen.** Factory defines a few required files at known paths; skills read and follow them; bootstrap fails loudly if one is missing. Reuses hold-or-fold's existing `docs/agents/` docs, no duplication, a new product fills in the same files.
- **B. One config file.** All product facts (tracker commands, labels) in `repos.yaml`. Script-friendly, but duplicates hold-or-fold's existing tracker and label docs.
- **C. Per-product skill overrides.** Each workspace ships its own stage skills. Most flexible, but products can silently rewrite the process, breaking "inner layers may only tighten".

**How the factory tracks Matt Pocock's skills upstream**
- **A. Untouched upstream copy stored next to the factory's edited copy.** Works offline, but stores every skill twice.
- **B. git subtree.** Git-native, but pulls in his whole repo and makes renaming or mixing skills awkward.
- **C. Lockfile plus 3-way merge, chosen.** The lockfile records the upstream commit each skill came from; sync rebuilds the base from upstream at that commit. Nothing is duplicated, renames and mixed skills work, and upstream is only needed at sync time.

## 5. Authority split

| Owned by L1 factory (L2 may only tighten) | Owned by L2 workspace (factory obeys) |
|---|---|
| Stage list and status state machine (spec §4.1) | Which tracker, and how to read/label/comment |
| Definition of Ready, eligibility, loop caps | Label strings for each factory status |
| PR checklist, review rubric | Repos, URLs, branches, `owns`, factory version pin |
| Deny rules, hooks, git safety rules | Protected paths (agents may not edit) |
| Run-log format | Domain docs, glossary, ADRs, document-ownership rules |

A workspace tightens a factory rule by stating the stricter value in its own `AGENTS.md` (e.g. "review loop cap: 2"). Skills apply the stricter of the two. A looser value is ignored and reported.

## 6. The workspace contract (v1)

Documented in the factory at `contract/workspace-contract.md`. A workspace must provide:

| Path (relative to workspace root) | Purpose | Read by |
|---|---|---|
| `repos.yaml` | Machine facts, schema below | `bootstrap.sh`, hooks, triage |
| `AGENTS.md` (with `CLAUDE.md` → `@AGENTS.md`) | Product context; may tighten factory rules | every agent session |
| `docs/agents/issue-tracker.md` | How to read, list, label, comment on, create tickets | all stage skills |
| `docs/agents/triage-labels.md` | Map from each **factory status** to the product's label string | all stage skills |

Paths to the tracker and label docs are overridable in `repos.yaml` (`agents.issue_tracker`, `agents.labels`) for products that keep them elsewhere. Everything else (ADRs, architecture, specs) is found through `AGENTS.md`, not through fixed paths.

### `repos.yaml` schema

```yaml
contract_version: 1
factory_version: v0.1.0          # factory tag this product runs on
product: hold-or-fold
agents:                          # optional path overrides
  issue_tracker: docs/agents/issue-tracker.md
  labels: docs/agents/triage-labels.md
repos:
  - name: hold-or-fold-engine    # folder under repos/
    url: https://github.com/hualinh1012/hold-or-fold-engine.git
    branch: main
    owns: [cards, evaluator, betting, pots]
    protected: []                # globs agents may not edit, repo-relative
  # ... 8 more
protected:                       # globs across all repos (optional)
  - "**/migrations/**"
```

`owns` values for hold-or-fold come from `docs/architecture/repos/*.md`. Protected globs for hold-or-fold (proposal, user confirms in the workspace PR): migrations, wallet/settlement, auth/credential code, `hold-or-fold-infra` production stacks.

### Factory statuses that need a label

`triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `in-progress`, `in-review`, `changes-requested`, `approved`, `needs-human`, `wontfix`, plus size labels `XS`, `S`, `M`, `L`.

The factory has no separate `agent-ok` flag: the spec's "Ready + `agent-ok`" **is** the `ready-for-agent` status, and "Ready, human only" is `ready-for-human` (decided with the user). Status labels are exclusive: moving a ticket to a new status removes the old status label. Done is a closed issue (via the merged PR); `wontfix` is closed with that label. hold-or-fold already maps five statuses; the workspace PR adds the rest to its `triage-labels.md` table. The spec's §4.3 is updated to match.

## 7. Factory repo layout

```
development-factory/
├── AGENTS.md                    the instruction file: guardrails, precedence, workspace contract pointer
├── CLAUDE.md                    @AGENTS.md (shim only)
├── .agents/skills/              THE skills: factory-owned copies of Matt Pocock skills + factory-only skills (§8.5),
│                                including per-agent metadata such as agents/openai.yaml
├── guards/                      agent-neutral guard logic: check-git-command, check-protected-path, scan-secrets
├── githooks/                    pre-commit, pre-push: call guards/, installed into every repo by bootstrap
├── adapters/                    per-agent wiring, one folder each
│   ├── claude/                  settings.json (deny rules + PreToolUse hooks calling guards/), launch profile
│   └── codex/                   config + launch profile
├── .claude/
│   ├── settings.json            light rules for humans working in the factory
│   └── skills -> ../.agents/skills   symlink, so Claude Code finds the same skills
├── skills.lock.yaml             where each skill came from upstream, at which commit (§8.5)
├── THIRD_PARTY_LICENSES/mattpocock-skills.LICENSE   MIT notice, required by the licence
├── contract/workspace-contract.md
├── rules/                       definition-of-ready.md, eligibility.md, pr-checklist.md, review-rubric.md
├── workflows/                   state-machine.md, stages.md, limits.md
├── templates/                   ticket.md, pr.md, adr.md, repos.yaml, workspace-skeleton/ (for new products)
├── bin/
│   ├── bootstrap.sh             clone/update a product tree and validate the contract
│   └── factory-run              launcher: --agent <name>, cd into target repo, start that agent with factory wiring, write run log
├── .gitignore                   products/, .idea/, runs/
└── software-factory-spec.md     updated: products/<name>-workspace, workspace contract
```

Skills keep their upstream names (`triage`, `implement`, …) so the lockfile and sync stay simple. hold-or-fold stops installing the Matt Pocock plugin separately; the factory provides these skills, so there is one `triage` and one set of rules per label.

## 8. Key mechanics

### 8.1 Bootstrap (`bin/bootstrap.sh <workspace-git-url> [--ref <ref>]`)
1. Clone or fast-forward the workspace into `products/<repo-name>/`.
2. Validate the contract: required files exist, `repos.yaml` parses, `contract_version` supported. Fail with a list of what's missing.
3. Compare `factory_version` with the factory's checked-out tag; warn on mismatch (fail under `--strict`, which cloud runs use).
4. Clone or fast-forward every repo in `repos.yaml` into `repos/<name>` on its `branch`. Never touch a repo with uncommitted changes; report it.
5. Print a summary table. Idempotent; safe to re-run.

Dependencies: `git`, `bash`, `yq` (checked up front with an install hint).

### 8.2 Making layers load from an L3 repo, for any agent
Agents differ in how far up they look for instructions: Claude Code reads `CLAUDE.md` from every parent folder; Codex reads `AGENTS.md` only from the git root down to the working folder, and an L3 repo is its own git root, so it would miss the factory and workspace files. Settings, hooks and skills generally load only from the project itself. So no agent session relies on parent-folder discovery; every session goes through `bin/factory-run`:

```
bin/factory-run --agent <claude|codex|…> [--stage <stage>] [--ticket <id>] <product>[/<repo>] [-- agent args]
```
1. `cd` into the repo (or the workspace root when no repo is given), verify `git rev-parse --show-toplevel`.
2. Load `adapters/<agent>/profile.sh`, which says how this agent starts interactively and headless, how it receives extra instruction files, extra skill folders and its guard wiring.
3. Hand the agent the three layers explicitly: factory `AGENTS.md`, workspace `AGENTS.md`, plus the repo's own (which it finds itself), and the skills folder `.agents/skills`.
4. With `--stage`, run headless with that stage's allowlist and append a JSON line to `runs/<date>.jsonl`: ticket, stage, product, agent, model, factory version, duration, outcome (spec §7).

Phase 0 ships adapters for **Claude Code** and **Codex**. Adding Grok or another agent means adding one `adapters/<name>/` folder; nothing else in the factory changes. Exact CLI flags for each agent are verified during planning.

### 8.3 Guardrails that hold for every agent
Mechanical enforcement must not depend on one agent's hook system, so it is layered:

1. **Git hooks (universal).** `bootstrap.sh` sets `core.hooksPath` to the factory's `githooks/` in every cloned repo's local git config (not committed to those repos). `pre-commit` runs `guards/scan-secrets` and `guards/check-protected-path` on staged files; `pre-push` blocks pushes to the default branch and force pushes. These fire whichever agent (or human) runs git.
2. **Agent adapters (early warning).** Where an agent supports pre-tool hooks (Claude Code `PreToolUse`), the adapter calls the same `guards/` scripts before the command runs, and adds deny rules (`rm -rf` outside the repo, `git reset --hard`, `git clean -fdx`, `sudo`, reading `.env*`/`*.pem`/`*.key`, `gh pr merge`). For agents without hooks, the adapter uses that agent's sandbox/approval settings where they exist.
3. **Server side (later phases).** Branch protection and scoped bot tokens (spec §5.1), which no agent can bypass.

`guards/` scripts take plain input (a command line or a file path) and return allow/deny with a reason, so every adapter and git hook shares one implementation.

### 8.4 Stage skills in Phase 0
Spec stages map onto the adopted skills; factory-only skills fill the gaps.

| Spec stage | Skill(s) | Phase 0 state |
|---|---|---|
| Triage / grill | `triage` (+ `grill-with-docs`, `to-tickets` for splits) | Adapted fully: Definition of Ready, sizing, `owns` routing, multi-repo split, exclusive status labels |
| Implement | `implement`, `tdd`, `pr` | Adopted as-is; factory rules added by link |
| Review | `code-review` | Adopted as-is; factory rules added by link |
| Feedback | `feedback` (factory-only) | First draft: read review/PR comments, fix on the same branch, respect loop caps |
| Sweep | `sweep` (factory-only) | First draft: stuck work, stale PRs, digest, metrics from `runs/` |
| Workspace setup | `setup-matt-pocock-skills` | Adopted; extended to also write `repos.yaml` and the full status table, so it produces a contract-compliant workspace |

**How factory rules get into adopted skills:** each adapted skill gets a short "Factory rules" section near the top that *links* to `rules/` and `workflows/` and to the workspace contract, instead of rewriting upstream prose. Small, well-placed edits keep 3-way merges clean. Only `triage` is edited more deeply in Phase 0.

**Which upstream skills are adopted** *(my call)*: everything under `skills/engineering/` and `skills/productivity/` at commit `6f7f783`, except `ask-matt` (a router over his own catalogue) and `wizard`. Not adopted: `in-progress/` and `deprecated/`. Per-agent metadata files (such as `agents/openai.yaml` for Codex) are kept, since the factory targets every agent. The upstream `in-progress/software-factory` vocabulary (task, run, trigger, runner, orchestrator) is used in the factory's own docs where it fits, so future syncs don't fight over terms.

### 8.5 Upstream sync (`sync-matt-pocock-skills`)
The factory owns its copies. Upstream is only read at sync time.

`skills.lock.yaml`:
```yaml
upstreams:
  mattpocock:
    repo: https://github.com/mattpocock/skills
skills:
  triage:
    sources:
      - upstream: mattpocock
        path: skills/engineering/triage
        commit: 6f7f7831a625f040a8e06a0e7954826b87ce775a   # base for the next merge
  feedback:
    sources: []          # factory-only, never synced
```
A skill may list several sources (mixed content) or none. Each source has its own commit, so a deferred merge on one skill doesn't move the base for others.

Sync steps (run by hand, on a branch in the factory):
1. Fetch upstream into a temp dir; take `HEAD` (or a given ref) as *theirs*.
2. For each sourced skill, per file: base = upstream at the locked commit, ours = factory copy, theirs = new upstream. Merge with `git merge-file`.
3. Classify each skill: unchanged · upstream-only (applied) · ours-only (kept) · both changed, clean merge (applied) · conflict (agent proposes a resolution, marked for review) · file added/removed upstream.
4. List upstream skills not in the lockfile (offer to adopt) and locked sources that disappeared upstream (offer to detach: `sources: []`).
5. Bump the locked commits for applied skills only, write a sync report, open a PR to the factory. A human reviews and merges it (spec §5.3).

A script `bin/sync-upstream-skills` does steps 1–3 deterministically; the skill drives it, resolves conflicts, asks about adoptions and writes the PR. The script and the lockfile have no Matt-Pocock-specific logic, so another upstream can be added later.

## 9. hold-or-fold-workspace changes (separate PR to that repo)
- Add `repos.yaml` (9 repos, `owns`, `factory_version: v0.1.0`, protected globs).
- Slim the `repos/README.md` table to name + purpose; replace clone commands with "run `bin/bootstrap.sh` from the factory" (keep a manual fallback pointing at `repos.yaml`).
- Extend `docs/agents/triage-labels.md` with the missing factory statuses; create those labels on GitHub with `gh label create` (asks first).
- Note in `AGENTS.md` that the workspace follows the factory contract and gets its skills from the factory (no separate Matt Pocock plugin install).

## 10. Exit check (Phase 0 done)
1. Fresh clone of the factory, `bin/bootstrap.sh git@github.com:hualinh1012/hold-or-fold-workspace.git` builds the full tree with 9 repos.
2. `bin/factory-run --agent claude hold-or-fold-workspace/hold-or-fold-engine`, and the same with `--agent codex`, each start a session that can state, from loaded context, one factory rule, one hold-or-fold fact and one engine-repo note (if the repo has an `AGENTS.md`), lists the factory skills (`triage`, `implement`, …), and is blocked when trying `git push origin main` (by the git hook, whichever agent).
3. Genericity check: `grep -ri "hold-or-fold\|poker" ` over the factory (excluding `products/` and the spec's examples) returns nothing.
4. `sync-matt-pocock-skills` run against the locked commit reports every skill as unchanged or ours-only (no spurious diffs).
5. Tag the factory `v0.1.0`.

## 11. Calls made after the builder check (author's calls, user may override)
- **Stages without a repo:** `factory-run <product>` (no repo) starts in the workspace root. Triage and sweep run there, because tickets live in the workspace repo's tracker.
- **Where guardrails live:** the agent-specific guardrails live in `adapters/<agent>/` and are passed only by `factory-run`; the universal git hooks are installed only into product repos by `bootstrap.sh`. The factory's own `.claude/settings.json` holds only light rules, so a human working directly in the factory isn't blocked from their own flow. Agents may open PRs against the factory and workspace repos but never merge them (spec §5.3).
- **Headless permissions:** no `bypassPermissions`. Each stage gets an explicit allowlist in `workflows/stages.md`, which each adapter translates into its agent's form (e.g. `--allowedTools` for Claude Code). For example, triage may run `gh issue view|list|edit|comment` and read files, but not edit or push.
- **Protected paths:** hard block in Phase 0. No agent implements code before Phase 2, so the human-approval path (a ticket label read by the hook) is designed in Phase 2.
- **Platforms:** bash on macOS and Linux. Windows users run through WSL. The workspace README keeps a manual PowerShell fallback.
- **Repo URLs:** HTTPS in `repos.yaml`. Locally it uses the user's git credentials; in the cloud a token is set up through `gh auth setup-git`.
- **Genericity grep:** excludes `products/`, `docs/phases/` and the spec's example blocks.

## 12. Left to the builder
- Wording of rules, rubric and skill bodies (following spec §4–5).
- Regex set for the fallback secret scan.
- Whether `factory-run` is bash or a small script in another language (bash preferred, no new runtime).
- `owns` keywords per repo, derived from the repo designs.
