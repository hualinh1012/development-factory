# Factory Phase 0 (Scaffold) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn this repo into the generic L1 factory: it has guardrails for any coding agent, a workspace contract, a bootstrap, a multi-agent launcher, factory-owned copies of the Matt Pocock skills with a lockfile-based upstream sync, and a contract-compliant hold-or-fold workspace.

**Architecture:** Plain bash scripts with small python3 (stdlib only) helpers. Agent-neutral logic lives in `guards/` and `bin/`. Per-agent wiring lives in `adapters/<agent>/`. Skills live in `.agents/skills/`, with `.claude/skills` as a symlink to it. Product facts are read from the workspace contract files (`repos.yaml`, `AGENTS.md`, `docs/agents/*.md`) and never copied into the factory.

**Tech Stack:** bash 3.2+ (macOS default), git ≥ 2.30, `yq` v4 (mikefarah), `jq`, python3 ≥ 3.9 (stdlib only), optional `gitleaks`. Tests are plain bash scripts with a tiny assert library and no test framework.

**Spec:** `docs/superpowers/specs/2026-11-27-factory-phase0-design.md` (approved), parent `software-factory-spec.md`.

## Global Constraints

- **Genericity:** nothing outside `products/`, `docs/superpowers/` and `tests/fixtures/` may contain `hold-or-fold`, `holdorfold` or `poker` (case-insensitive). Enforced by `tests/genericity.test.sh`.
- **Instruction files:** `AGENTS.md` is the instruction file at every layer. `CLAUDE.md` contains exactly `@AGENTS.md`.
- **Skills location:** `.agents/skills/<name>/SKILL.md`. `.claude/skills` is a relative symlink to `../.agents/skills`.
- **Workspace location:** `products/<workspace-repo-name>/`, gitignored by the factory.
- **Contract version:** `contract_version: 1`. Required files: `repos.yaml`, `AGENTS.md`, `CLAUDE.md`, plus the tracker and labels docs at `docs/agents/issue-tracker.md` and `docs/agents/triage-labels.md`, overridable through `agents.issue_tracker` / `agents.labels` in `repos.yaml`.
- **Factory statuses (exact strings):** `triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `in-progress`, `in-review`, `changes-requested`, `approved`, `needs-human`, `wontfix`. Sizes: `XS`, `S`, `M`, `L`. There is no `agent-ok` label. Status labels are exclusive.
- **Limits (spec §4.5):** 3 review→fix cycles per PR, 2 implement attempts per ticket, 2 CI-fix attempts per push, 60 min per stage run.
- **Guard exit codes:** `0` = allow, `2` = deny with a one-line reason on stderr (this matches the Claude Code PreToolUse block convention). Any other code is an internal error, treated as deny.
- **Repo URLs** in `repos.yaml` are HTTPS.
- **Upstream skills:** `https://github.com/mattpocock/skills` at commit `6f7f7831a625f040a8e06a0e7954826b87ce775a`. Adopt everything under `skills/engineering/` and `skills/productivity/` except `ask-matt` and `wizard`. Keep `agents/openai.yaml` files. Upstream `README.md` files are not skills; skip them.
- **No network in tests.** Every test uses local git repos created in a temp dir (`file://` URLs).
- **Git safety in this repo:** all work happens on branch `phase0-scaffold`. Never push or create remote labels without asking the user first.

## Review Focus

1. **`repos.yaml` with a repo whose working tree is dirty or on another branch:** bootstrap must skip it with a warning and never stash, reset or switch it. → test in Task 4 (`test_dirty_repo_untouched`).
2. **Bare `git push` while the current branch is the default branch,** and `git push origin HEAD:main`: both must be denied, not just `git push origin main`. → tests in Task 2.
3. **A file path outside any product tree** (e.g. editing the factory itself): the protected-path guard must allow it, not crash because no `repos.yaml` is found. → test in Task 2.
4. **Sync where a skill was deleted locally but still exists in the lockfile, or an upstream file was removed:** the report says so explicitly and nothing is silently re-created. → tests in Task 7.
5. **An agent CLI that isn't installed** (`--agent codex` without codex on PATH): `factory-run` exits non-zero with an install hint, and still writes a run-log line with `outcome: "agent-missing"` when `--stage` is set. → test in Task 6.

---

## File Map

| Path | Responsibility | Task |
|---|---|---|
| `.gitignore` | ignore `products/`, `runs/`, `.idea/` | 1 |
| `tests/lib.sh`, `tests/run.sh` | assert helpers, test runner | 1 |
| `tests/helpers/fixtures.sh` | build temp git repos / fake workspaces | 1 |
| `guards/check-git-command` | allow/deny a shell command line | 2 |
| `guards/check-protected-path` | allow/deny editing a file path | 2 |
| `guards/scan-secrets` | scan staged diff for secrets | 2 |
| `guards/lib/repos_yaml.sh` | `find_repos_yaml`, `yaml_json` | 2 |
| `guards/lib/globmatch.py` | `**`-aware glob match | 2 |
| `githooks/pre-commit`, `githooks/pre-push` | universal enforcement | 3 |
| `bin/bootstrap.sh`, `bin/lib/contract.sh` | build product tree, validate contract | 4 |
| `AGENTS.md`, `CLAUDE.md`, `contract/`, `rules/`, `workflows/`, `templates/` | factory docs | 5 |
| `workflows/stages.yaml` | machine-readable stage allowlists | 5 |
| `bin/factory-run`, `adapters/claude/*`, `adapters/codex/*` | multi-agent launcher | 6 |
| `bin/sync-upstream-skills`, `bin/lib/skillsync.py`, `skills.lock.yaml` | import + 3-way sync | 7 |
| `.agents/skills/**`, `.claude/skills` symlink, `THIRD_PARTY_LICENSES/` | adopted skills | 8 |
| `.agents/skills/{triage,feedback,sweep,setup-matt-pocock-skills,sync-matt-pocock-skills}` | factory adaptations | 9 |
| `software-factory-spec.md` | spec updated to the design | 10 |
| `products/hold-or-fold-workspace/*` | workspace PR | 11 |

---

### Task 1: Branch, ignore rules, test harness

**Files:**
- Create: `.gitignore`, `tests/lib.sh`, `tests/run.sh`, `tests/helpers/fixtures.sh`, `tests/harness.test.sh`

**Interfaces:**
- Produces: `tests/lib.sh` functions `assert_eq <expected> <actual> [msg]`, `assert_exit <code> <cmd...>`, `assert_contains <haystack> <needle>`, `assert_file <path>`, `mktmp` (echoes a new temp dir, auto-cleaned on exit). Every `*.test.sh` defines functions named `test_*`; `tests/run.sh [file...]` runs them all, prints `PASS`/`FAIL name`, and exits non-zero on any failure.
- Produces: `tests/helpers/fixtures.sh`: `make_repo <dir> [branch=main]` (init + one commit), `make_bare_from <src_dir> <bare_dir>`, `make_workspace <dir> <repos_json>`, which writes a contract-compliant workspace whose `repos.yaml` lists the given `[{name,url,branch}]`.

- [ ] **Step 1:** `git switch -c phase0-scaffold` (the untracked spec, `docs/` and `.idea/` come along).
- [ ] **Step 2:** Write `.gitignore` with `/products/`, `/runs/`, `.idea/`, `.DS_Store`.
- [ ] **Step 3:** Write `tests/harness.test.sh` with `test_assert_eq_passes`, `test_make_repo_has_commit` (`git -C $d rev-parse HEAD` succeeds), and `test_make_workspace_writes_repos_yaml` (`yq '.contract_version' repos.yaml` == `1`).
- [ ] **Step 4:** Run `tests/run.sh tests/harness.test.sh`. Expected: it fails because the libs don't exist yet.
- [ ] **Step 5:** Implement `tests/lib.sh`, `tests/run.sh` and `tests/helpers/fixtures.sh`. `run.sh` first checks that `yq`, `jq`, `git` and `python3` exist; if any is missing it prints `missing dependency: <name> (brew install <name>)` and exits 1.
- [ ] **Step 6:** Run `tests/run.sh`. Expected: 3 PASS.
- [ ] **Step 7:** Commit `chore: test harness and ignore rules` (also commit `software-factory-spec.md` and `docs/superpowers/` as they are).

### Task 2: Agent-neutral guards

**Files:**
- Create: `guards/check-git-command`, `guards/check-protected-path`, `guards/scan-secrets`, `guards/lib/repos_yaml.sh`, `guards/lib/globmatch.py`
- Test: `tests/guards.test.sh`

**Interfaces:**
- Produces: `guards/check-git-command "<full command line>"`. It reads the current directory's git repo to resolve the default branch, in this order: `git symbolic-ref --short refs/remotes/origin/HEAD` with `origin/` stripped, otherwise `main`. Exit 0/2.
- Produces: `guards/check-protected-path <path>`. The path may be relative to `$PWD`. Exit 0/2.
- Produces: `guards/scan-secrets --staged` (scans `git diff --cached`) or `guards/scan-secrets <file>...`. Exit 0/2; stderr names the file and rule but never prints the matched secret.
- Produces: `guards/lib/repos_yaml.sh` with `find_repos_yaml <start_dir>` (walks upward and echoes the path of the nearest `repos.yaml`, or nothing) and `yaml_json <file>` (`yq -o=json`).
- Produces: `python3 guards/lib/globmatch.py <relpath> <glob>...` exits 0 if any glob matches. `**` matches zero or more path segments and `*` matches within one segment.

Denied by `check-git-command`. Split the command on `&&`, `||`, `;` and `|`, and check each part:
- `git push` with `-f`, `--force`, `--force-with-lease`, `--force-if-includes`, or any refspec starting with `+`
- `git push` whose destination ref is the default branch: `origin main`, `origin HEAD:main`, `origin x:refs/heads/main`, or a bare `git push` / `git push origin` while the current branch is the default branch
- `gh pr merge`
- `git reset --hard`, `git clean -f…`, `git branch -D <default>`, `git checkout -- .`, `git restore .`
- `git commit` with `--no-verify` / `-n`, and `git push --no-verify` (these would skip the universal git hooks)

- [ ] **Step 1: Write the failing tests** in `tests/guards.test.sh`. Each one builds a temp repo whose `origin` has HEAD → `main`:
  - `test_push_feature_allowed`: `git push -u origin feat/x` → exit 0
  - `test_push_main_denied`: `git push origin main` → 2
  - `test_push_head_colon_main_denied`: `git push origin HEAD:main` → 2
  - `test_bare_push_on_main_denied`: on branch `main`, `git push` → 2; on branch `feat`, `git push` → 0
  - `test_force_push_denied`: `git push --force-with-lease origin feat` → 2; `git push origin +feat` → 2
  - `test_gh_pr_merge_denied`: `gh pr merge 12 --squash` → 2
  - `test_chained_command_denied`: `git add . && git push origin main` → 2
  - `test_no_verify_denied`: `git commit -n -m x` → 2
  - `test_non_git_allowed`: `ls -la` → 0
  - `test_protected_global_glob`: workspace `protected: ["**/migrations/**"]`, path `<ws>/repos/api/db/migrations/001.sql` → 2
  - `test_protected_repo_glob`: repo `api` has `protected: ["internal/wallet/**"]`; `repos/api/internal/wallet/x.go` → 2; `repos/web/internal/wallet/x.go` → 0
  - `test_path_outside_product_allowed`: `/tmp/somewhere/file.txt` → 0
  - `test_secret_aws_key_blocked`: stage a file containing `AKIA` followed by 16 uppercase alphanumerics; `scan-secrets --staged` → 2, and stderr does not contain the key
  - `test_secret_clean_allowed`: stage `hello` → 0
- [ ] **Step 2:** Run `tests/run.sh tests/guards.test.sh`. Expected: all FAIL (scripts missing).
- [ ] **Step 3: Implement the guards.** `check-protected-path` finds the nearest `repos.yaml`. If the path lies under `<ws>/repos/<name>/`, it checks the global globs plus that repo's globs against the repo-relative path. Otherwise it checks only the global globs against the workspace-relative path. `scan-secrets` uses `gitleaks git --staged --no-banner` (or `gitleaks protect --staged` on older versions) when gitleaks is installed. Otherwise it runs a built-in regex set over the added lines: AWS access key id, `-----BEGIN [A-Z ]*PRIVATE KEY-----`, GitHub tokens `gh[pousr]_[A-Za-z0-9]{36,}`, Slack `xox[baprs]-`, a generic `(?i)(api[_-]?key|secret|password|token)\s*[:=]\s*['"][^'"]{12,}['"]`, and `sk-[A-Za-z0-9]{32,}`.
- [ ] **Step 4:** Run `tests/run.sh tests/guards.test.sh`. Expected: all PASS.
- [ ] **Step 5:** Commit `feat(guards): agent-neutral git, protected-path and secret guards`.

### Task 3: Universal git hooks

**Files:**
- Create: `githooks/pre-commit`, `githooks/pre-push`
- Test: `tests/githooks.test.sh`

**Interfaces:**
- Consumes: Task 2 guards.
- Produces: hooks that resolve the factory root from their own location (`$(cd "$(dirname "$0")/.." && pwd)`), so `core.hooksPath=<factory>/githooks` is the only wiring needed.
- `pre-commit`: runs `guards/scan-secrets --staged`, then `guards/check-protected-path` on each staged path (`git diff --cached --name-only --diff-filter=ACMRD`). Exits 1 on any deny and echoes the reason.
- `pre-push`: reads `<local ref> <local sha> <remote ref> <remote sha>` lines from stdin. It denies when the remote ref is `refs/heads/<default>`, or when the push is a non-fast-forward (`remote sha` isn't all zeros and isn't an ancestor of `local sha`).

- [ ] **Step 1: Write the failing tests:** `test_hook_blocks_secret_commit`, `test_hook_blocks_protected_commit`, `test_hook_allows_clean_commit`, `test_hook_blocks_push_to_main` (to a local bare remote), `test_hook_blocks_force_push`, `test_hook_allows_feature_push`. Each sets `git config core.hooksPath <factory>/githooks` in a fixture repo inside a fixture workspace.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement both hooks (bash, `set -euo pipefail`, executable).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat(githooks): pre-commit and pre-push enforcement`.

### Task 4: Bootstrap and contract validation

**Files:**
- Create: `bin/bootstrap.sh`, `bin/lib/contract.sh`
- Test: `tests/bootstrap.test.sh`

**Interfaces:**
- Produces: `bin/bootstrap.sh <workspace-git-url> [--ref <ref>] [--strict] [--products-dir <dir>]`. The default products dir is `<factory>/products`. The workspace folder name is the URL basename without `.git`.
- Produces: `bin/lib/contract.sh` → `validate_workspace <ws_dir>`. Exit 0 = valid. Otherwise exit 1 with one `missing: <path>` or `invalid: <reason>` line per problem. Checks: required files exist (honouring the `agents.*` overrides), `repos.yaml` parses, `contract_version == 1`, `factory_version` and `product` are non-empty, each repo has `name`, `url` and `branch`, and repo names are unique.
- Produces: `factory_version_check <ws_dir>`. It compares `factory_version` with `git -C <factory> describe --tags --exact-match`. On mismatch it prints `warn: workspace pins vX, factory is at Y`. With `--strict` the mismatch is fatal (exit 1).
- Behaviour per repo: if it's missing, `git clone --branch <branch> <url> repos/<name>`. If it exists and is clean and on `<branch>`, `git pull --ff-only`. If it's dirty or on another branch, print `skip: <name> (dirty|on <branch>)` and don't touch it. In every repo, set `git config core.hooksPath <factory>/githooks`. Finish with a summary table: name, branch, sha, action.

- [ ] **Step 1: Write the failing tests** (fixture bare repos for a workspace and two code repos):
  - `test_fresh_bootstrap_clones_all`: both repos exist under `products/<ws>/repos/`, each with `core.hooksPath` set
  - `test_rerun_is_idempotent`: a second run exits 0; action `updated` or `up-to-date`
  - `test_dirty_repo_untouched`: an uncommitted file stays, the output contains `skip: api (dirty)`, and the HEAD sha is unchanged
  - `test_missing_contract_file_fails`: remove `docs/agents/triage-labels.md` → exit 1, output contains `missing: docs/agents/triage-labels.md`
  - `test_override_paths_honoured`: `agents.labels: docs/labels.md` with that file present → valid
  - `test_strict_version_mismatch_fails`: the workspace pins `v9.9.9` → exit 1 with `--strict`, exit 0 plus a `warn:` without it
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement `contract.sh` and then `bootstrap.sh`. Check dependencies up front (`git`, `yq`, `jq`) and print a brew/apt hint.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat(bootstrap): build product tree and validate workspace contract`.

### Task 5: Factory instruction files, rules, workflows, templates, contract doc

**Files:**
- Create: `AGENTS.md`, `CLAUDE.md`, `contract/workspace-contract.md`, `rules/definition-of-ready.md`, `rules/eligibility.md`, `rules/pr-checklist.md`, `rules/review-rubric.md`, `workflows/state-machine.md`, `workflows/stages.md`, `workflows/stages.yaml`, `workflows/limits.md`, `templates/ticket.md`, `templates/pr.md`, `templates/adr.md`, `templates/repos.yaml`, `templates/workspace-skeleton/` (`AGENTS.md`, `CLAUDE.md`, `repos.yaml`, `docs/agents/issue-tracker.md`, `docs/agents/triage-labels.md`), `.claude/settings.json`
- Test: `tests/docs.test.sh`, `tests/genericity.test.sh`

**Interfaces:**
- Produces: `workflows/stages.yaml`. Adapters (Task 6) and skills read it:
  ```yaml
  stages:
    triage:   {cwd: workspace, edit: false, timeout_min: 60, commands: ["gh issue view", "gh issue list", "gh issue edit", "gh issue comment", "gh issue create", "gh label list", "gh api", "git log", "git show"]}
    implement:{cwd: repo, edit: true, timeout_min: 60, commands: ["git status", "git diff", "git log", "git add", "git commit", "git switch -c", "git push -u origin", "gh pr create", "gh pr view", "gh issue view", "gh issue comment", "gh issue edit"], repo_commands: true}
    review:   {cwd: repo, edit: false, timeout_min: 60, commands: ["git diff", "git log", "gh pr view", "gh pr diff", "gh pr review", "gh pr comment", "gh issue view", "gh issue edit"], repo_commands: true}
    feedback: {cwd: repo, edit: true, timeout_min: 60, commands: <implement commands> + ["gh pr view --comments", "gh api"], repo_commands: true}
    sweep:    {cwd: workspace, edit: false, timeout_min: 60, commands: ["gh issue list", "gh issue view", "gh issue edit", "gh issue comment", "gh pr list", "gh pr view", "gh pr close", "gh pr comment"]}
  ```
  `repo_commands: true` means the target repo's optional `repos[].commands` map in `repos.yaml` (e.g. `test: "go test ./..."`) is appended to the allowlist. Add `commands` as an optional repo field in `contract/workspace-contract.md` and `templates/repos.yaml`.
- Produces: `templates/workspace-skeleton/` must pass `validate_workspace` (Task 4).

Content requirements:
- **`AGENTS.md` (≤ 120 lines):**
  - the precedence `L1 > L2 > L3` and "lower layers only add constraints"
  - how to find the workspace (nearest `repos.yaml`) and its contract files
  - the soft rules from spec §5.2, verbatim in meaning
  - "never merge, never push to the default branch, never skip hooks"
  - where `rules/`, `workflows/` and `.agents/skills/` are
  - how a workspace tightens a rule: it states the stricter value in its own `AGENTS.md`; skills apply the stricter value and report a looser one as ignored
- **`CLAUDE.md`:** exactly `@AGENTS.md`.
- **`.claude/settings.json` (light, for humans):** only `permissions.deny` for `Bash(git push --force:*)`, `Bash(gh pr merge:*)`, `Read(./products/**/.env*)`.
- **`rules/*.md` and `workflows/*.md`:** spec §4.1–4.6 and §5, rewritten with the factory status strings from Global Constraints. Each fact lives in one file; the others link to it.
- **`contract/workspace-contract.md`:** design §6, including the optional `commands` field and the status table every workspace must map.

- [ ] **Step 1: Write the failing tests:**
  - `tests/docs.test.sh`:
    - `test_claude_md_is_shim` (file content == `@AGENTS.md`)
    - `test_skeleton_passes_contract` (`validate_workspace templates/workspace-skeleton` exits 0)
    - `test_stages_yaml_has_five_stages` (keys == `triage implement review feedback sweep`)
    - `test_contract_lists_all_statuses` (each of the 10 status strings appears in `contract/workspace-contract.md`)
    - `test_limits_values` (`workflows/limits.md` contains `3`, `2`, `2`, `60 min` in its table)
  - `tests/genericity.test.sh`: `test_no_product_terms`, which runs `git grep -inE 'hold-or-fold|holdorfold|poker' -- ':!products' ':!docs/superpowers' ':!tests/fixtures'` and expects no output.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Write the files.
- [ ] **Step 4:** Run `tests/run.sh`. Expected: all PASS.
- [ ] **Step 5:** Commit `docs: factory AGENTS.md, rules, workflows, contract and templates`.

### Task 6: Multi-agent launcher and adapters

**Files:**
- Create: `bin/factory-run`, `bin/lib/runlog.sh`, `adapters/claude/profile.sh`, `adapters/claude/settings.json`, `adapters/claude/hooks/pretooluse.sh`, `adapters/codex/profile.sh`, `adapters/README.md`
- Test: `tests/factory-run.test.sh`, `tests/claude-hook.test.sh`

**Interfaces:**
- Consumes: `guards/*` (Task 2), `workflows/stages.yaml` (Task 5), `find_repos_yaml` and `yaml_json` (Task 2).
- Produces the CLI: `bin/factory-run --agent <name> [--stage <stage>] [--ticket <id>] [--model <m>] [--prompt <text>] <product>[/<repo>] [-- extra agent args]`. `<product>` is the folder under `products/`. Without `/<repo>`, the working folder is the workspace root. Exit codes: the agent's own code; 124 on timeout; 127 if the agent is missing.
- Produces the adapter contract. Each `adapters/<agent>/profile.sh` is sourced and defines:
  - `agent_bin` (echoes the binary name)
  - `agent_install_hint`
  - `agent_build_args <mode: interactive|headless> <ctx_file> <stage_json|""> <prompt>`, which echoes one argument per line

  `<ctx_file>` is a temp markdown file written by `factory-run`. It lists absolute paths to the factory `AGENTS.md`, the workspace `AGENTS.md`, the tracker and labels docs, the skills dir `<factory>/.agents/skills`, and, when `--stage` is set, the stage name, ticket and the instruction "Follow the `<stage>` skill at `<path>/SKILL.md`".
- **Claude profile:**
  - interactive: `--add-dir <factory> --add-dir <ws> --settings <factory>/adapters/claude/settings.json --append-system-prompt-file <ctx_file>`
  - headless adds: `-p <prompt> --output-format json --allowedTools <mapped list>`
  - mapping: always `Read`, `Grep`, `Glob`; `Edit` and `Write` if `edit: true`; each command `c` → `Bash(c:*)`
  - `--model` is passed through
- **`adapters/claude/settings.json`:**
  - a `hooks.PreToolUse` entry with matcher `Bash|Edit|Write|MultiEdit|NotebookEdit` → `adapters/claude/hooks/pretooluse.sh`, using an absolute path resolved by `factory-run`, which writes a resolved copy into the temp dir
  - `permissions.deny`: `Bash(sudo:*)`, `Bash(rm -rf /:*)`, `Bash(git reset --hard:*)`, `Bash(git clean:*)`, `Bash(gh pr merge:*)`, `Read(**/.env*)`, `Read(**/*.pem)`, `Read(**/*.key)`
- **`pretooluse.sh`:** reads the hook JSON from stdin. For `Bash` it calls `check-git-command "$(jq -r .tool_input.command)"`; for file tools it calls `check-protected-path "$(jq -r .tool_input.file_path)"`. It exits with the guard's code and passes stderr through.
- **Codex profile (written from Codex docs, unverified locally because codex isn't installed):**
  - interactive: `codex --cd <dir> --add-dir <factory> --add-dir <ws> "<preamble>"`
  - headless: `codex exec --cd <dir> --add-dir <factory> --add-dir <ws> --sandbox <read-only|workspace-write> --json "<preamble + prompt>"`
  - The preamble is "Read these files first:" followed by the contents of `<ctx_file>`, because Codex doesn't load `AGENTS.md` above the git root.
  - `edit: false` → `read-only`. The command allowlist can't be expressed in Codex flags, so it's enforced by the git hooks plus the sandbox. This is recorded in `adapters/README.md`.
- Produces: `bin/lib/runlog.sh` → `runlog_append <json>` appends one line to `<factory>/runs/$(date +%F).jsonl`. Fields: `ts`, `ticket`, `stage`, `product`, `repo`, `agent`, `model`, `factory_version`, `duration_s`, `outcome` (`ok` | `fail` | `timeout` | `agent-missing`), `exit_code`.
- Timeout: `timeout_min` from `stages.yaml` via a background watchdog (`sleep` + `kill -TERM`, then `-KILL` 10 s later). No coreutils dependency. `FACTORY_TIMEOUT_S` overrides it, for tests.

- [ ] **Step 1: Write the failing tests.** Fake agents are scripts named `claude` / `codex` on a temp `PATH` that write their argv to a file and exit with `$FAKE_EXIT`:
  - `test_claude_interactive_args`: argv contains `--add-dir <factory>`, `--settings`, `--append-system-prompt-file`; cwd (recorded by the fake) == the repo dir
  - `test_workspace_root_when_no_repo`: `hold/` → cwd == the workspace root
  - `test_claude_headless_triage_allowlist`: `--stage triage` → argv has `-p` and an `--allowedTools` value containing `Bash(gh issue edit:*)` but not `Edit`
  - `test_repo_commands_added`: the repo has `commands: {test: "go test ./..."}`, stage implement → the allowlist contains `Bash(go test ./...:*)`
  - `test_codex_readonly_for_review`: argv contains `exec`, `--sandbox`, `read-only`
  - `test_runlog_line_written`: after `--stage triage --ticket 42`, the last line of `runs/*.jsonl` has `.ticket=="42"`, `.outcome=="ok"`, `.agent=="claude"`
  - `test_agent_missing`: no codex on PATH → exit 127, stderr has the install hint, and the run log has `outcome:"agent-missing"`
  - `test_timeout`: the fake sleeps 5 s with `FACTORY_TIMEOUT_S=1` → exit 124, `outcome:"timeout"`
  - `test_not_a_git_repo_fails`: target folder without `.git` → exit 1
  - `tests/claude-hook.test.sh`: `test_hook_denies_push_main` (stdin `{"tool_name":"Bash","tool_input":{"command":"git push origin main"}}` → exit 2) and `test_hook_allows_read` (`{"tool_name":"Read","tool_input":{"file_path":"x"}}` → 0)
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement the launcher, runlog and adapters.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Verify against the real Claude Code. Run `claude --help` and confirm `--append-system-prompt-file`, `--settings`, `--add-dir` and `--allowedTools` exist; if one is spelled differently, fix the profile. Then confirm that skills under `--add-dir <factory>` (via the `.claude/skills` symlink from Task 8) are discovered. If they aren't, switch the profile to `--plugin-dir <factory>` and add `.claude-plugin/plugin.json` (`{"name":"factory","skills":"./.agents/skills"}`). Record which mechanism worked in `adapters/README.md`.
- [ ] **Step 6:** Commit `feat(run): multi-agent launcher with claude and codex adapters`.

### Task 7: Upstream skill sync engine

**Files:**
- Create: `bin/sync-upstream-skills`, `bin/lib/skillsync.py`
- Test: `tests/sync.test.sh`

**Interfaces:**
- Produces the lockfile format (`skills.lock.yaml`):
  ```yaml
  upstreams:
    mattpocock: {repo: https://github.com/mattpocock/skills}
  skills:
    <name>:
      sources:
        - {upstream: mattpocock, path: skills/engineering/<name>, commit: <sha>}
  ```
  `sources: []` marks a factory-only skill. With several sources, files are mapped by relative path, and the first source wins on a name clash.
- Produces the CLI:
  - `bin/sync-upstream-skills import --upstream <u> --ref <ref> --path <upstream-path> --as <name>`: copies the files into `.agents/skills/<name>/` and adds a lock entry with the resolved full sha.
  - `bin/sync-upstream-skills merge [--upstream <u>] [--ref <ref>=HEAD] [--skill <name>]... [--apply]`: dry run by default.
  - `bin/sync-upstream-skills new [--upstream <u>] [--ref HEAD] [--glob 'skills/*/*/SKILL.md']`: lists upstream skill folders that aren't in the lock.
  - Both `merge` and `new` print a JSON report to stdout: `{"ref": sha, "skills": {name: {"status": ..., "files": {relpath: file_status}}}}`.
  - Skill status, worst-of its files: `unchanged` | `upstream-only` | `ours-only` | `merged-clean` | `conflict` | `missing-local` | `missing-upstream`.
  - File status adds `added-upstream` and `removed-upstream`.
  - With `--apply`: write merged content (conflicts keep `git merge-file` markers), add `added-upstream` files, never delete `removed-upstream` files (report only), and bump `commit` only for skills whose status isn't `conflict`, `missing-local` or `missing-upstream`.
  - Env `SKILLSYNC_REPO_<UPSTREAM>` overrides the repo URL, for tests.
- Implementation: python3 stdlib in `skillsync.py`. It reads the lock via `yq -o=json` and writes it with its own fixed-order emitter, so the output is stable and diffable. It clones the upstream once into a temp dir, uses `git show <sha>:<path>` for the base and theirs, and `git merge-file -p ours base theirs` for the 3-way merge.

- [ ] **Step 1: Write the failing tests** against a fixture upstream repo with commits C1 (skill `alpha/SKILL.md`, `beta/SKILL.md`) and C2 (changes alpha line 1, adds `beta/NOTES.md`, adds skill `gamma`):
  - `test_import_creates_lock_entry`: import alpha at C1 → the file is copied and the lock commit == C1's full sha
  - `test_unchanged_at_same_ref`: merge `--ref C1` → alpha `unchanged`
  - `test_upstream_only_applied`: merge `--ref C2 --apply` → alpha content == C2 and the lock commit == C2
  - `test_ours_only_kept`: edit local alpha line 5; merge `--ref C1` → `ours-only`
  - `test_clean_merge`: local edit on line 5 + upstream edit on line 1 → `merged-clean`, both edits present
  - `test_conflict_not_bumped`: both edit line 1 → `conflict`, markers in the file, lock commit still C1
  - `test_added_upstream_file`: beta at C2 → `files["NOTES.md"]=="added-upstream"`, the file is created on `--apply`
  - `test_removed_upstream_file_kept`: an upstream commit deletes alpha's file → reported `removed-upstream` and the local file still exists
  - `test_missing_local_reported`: `rm -r .agents/skills/alpha` → `missing-local` and nothing re-created
  - `test_new_lists_gamma`: `new --ref C2` lists `gamma`
  - `test_factory_only_skipped`: a skill with `sources: []` doesn't appear in the merge report
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat(sync): lockfile-based 3-way upstream skill sync`.

### Task 8: Adopt the Matt Pocock skills

**Files:**
- Create: `.agents/skills/<25 skills>/**`, `skills.lock.yaml`, `.claude/skills` (symlink → `../.agents/skills`), `THIRD_PARTY_LICENSES/mattpocock-skills.LICENSE`
- Test: `tests/skills.test.sh`

The 25 skills:
- **engineering** (18): `code-review codebase-design diagnosing-bugs domain-modeling grill-with-docs implement implement-spec improve-codebase-architecture pr prototype research retro setup-matt-pocock-skills tdd to-spec to-tickets triage wayfinder`
- **productivity** (7): `grill-me grilling handoff teach to-questionnaire wait-what writing-for-agents`

- [ ] **Step 1: Write the failing tests:**
  - `test_every_skill_has_frontmatter` (each `.agents/skills/*/SKILL.md` starts with `---` and has `name:` equal to its folder)
  - `test_lock_matches_dirs` (lock keys == folder names)
  - `test_claude_symlink` (`readlink .claude/skills` == `../.agents/skills`)
  - `test_license_present`
  - `test_sync_clean_at_pin`: needs network, so skip it unless `NETWORK_TESTS=1`. `merge --ref 6f7f7831a625f040a8e06a0e7954826b87ce775a` → every skill `unchanged`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** For each of the 25, run `bin/sync-upstream-skills import --upstream mattpocock --ref 6f7f7831a625f040a8e06a0e7954826b87ce775a --path skills/<group>/<name> --as <name>`. Then copy the upstream `LICENSE` into `THIRD_PARTY_LICENSES/` and create the symlink.
- [ ] **Step 4:** Run `tests/run.sh` (plus `NETWORK_TESTS=1 tests/run.sh tests/skills.test.sh`). Expected: PASS. The genericity test still passes.
- [ ] **Step 5:** Commit `feat(skills): adopt mattpocock/skills at 6f7f783 as factory-owned copies`. Commit only the imported files, with no edits, so later diffs show the factory's own changes.

### Task 9: Factory adaptations and factory-only skills

**Files:**
- Modify: `.agents/skills/triage/SKILL.md`, `.agents/skills/implement/SKILL.md`, `.agents/skills/code-review/SKILL.md`, `.agents/skills/pr/SKILL.md`, `.agents/skills/tdd/SKILL.md`, `.agents/skills/setup-matt-pocock-skills/SKILL.md`
- Create: `.agents/skills/feedback/SKILL.md`, `.agents/skills/sweep/SKILL.md`, `.agents/skills/sync-matt-pocock-skills/SKILL.md`, `.agents/skills/_shared/factory-preamble.md`; lock entries with `sources: []` for the three new skills
- Test: extend `tests/skills.test.sh`

**Interfaces:**
- Produces: `.agents/skills/_shared/factory-preamble.md`, the shared preamble that every adapted skill links to:
  - locate the workspace (nearest `repos.yaml`)
  - read the tracker and labels docs from the contract
  - apply the stricter of the factory and workspace rules
  - check `git rev-parse --show-toplevel` before any git operation
  - respect `workflows/limits.md`
- Adapted skills get one inserted section, `## Factory rules`, placed right after the H1. It holds 3–8 lines of links to the preamble and the relevant `rules/` / `workflows/` files, and makes no other edits.
- **Exception, `triage`:** it also gets these changes:
  - its states mapped to the factory status set, with exclusive labels and `ready-for-agent` as the agent gate
  - a step that checks `rules/definition-of-ready.md`
  - sizing `XS/S/M/L`
  - repo routing via `repos.yaml` `owns` (writes `Target repo: <name>` in the enriched ticket)
  - multi-repo split via `to-tickets` into per-repo child tickets with explicit order
  - `needs-human` when it touches `protected` globs
- **Exception, `setup-matt-pocock-skills`:** it gets an added section to write `repos.yaml` (from `templates/repos.yaml`) and the full factory status table, so its output passes `validate_workspace`.
- **`feedback`:**
  - trigger: `changes-requested` or a human PR comment
  - reads the review comments via the tracker doc, fixes on the same branch, pushes, and moves the ticket to `in-review`
  - counts cycles from PR comments tagged `<!-- factory:feedback-cycle N -->` and moves to `needs-human` at 3
- **`sweep`:**
  - finds `in-progress`/`in-review` items with no activity for > 24 h and comments on them
  - finds PRs with no activity for 14 days: comments, then closes them on the next sweep
  - writes a daily digest issue comment, and computes the spec §1.3 metrics it can from `runs/*.jsonl` and the tracker
- **`sync-matt-pocock-skills`:**
  1. creates a branch `sync/mattpocock-<shortsha>`
  2. runs `bin/sync-upstream-skills merge --upstream mattpocock` (dry run) and shows the report
  3. runs `--apply`
  4. for each `conflict`, resolves it keeping the factory's intent and lists each resolution in the PR
  5. asks the user before adopting anything `new` lists, or detaching `missing-upstream` sources (`sources: []`)
  6. reruns the tests and opens a PR whose body is the report. Never merges.

- [ ] **Step 1: Write the failing tests:**
  - `test_adapted_skills_have_factory_rules` (the 6 files contain `## Factory rules`)
  - `test_factory_only_skills_in_lock_with_no_sources`
  - `test_triage_mentions_all_statuses` (all 10 status strings and `repos.yaml`)
  - `test_feedback_cap_is_3`
  - `test_sync_reports_ours_only` (`NETWORK_TESTS=1`: merge at the pinned sha → adapted skills `ours-only`, all others `unchanged`)
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Write the edits and the new skills.
- [ ] **Step 4:** Run all tests (and the network test). Expected: PASS, genericity included.
- [ ] **Step 5:** Commit `feat(skills): factory rules in adopted skills; feedback, sweep, sync skills`.

### Task 10: Update the parent spec

**Files:**
- Modify: `software-factory-spec.md`

The changes:
- §3.2 layout: `products/<product>-workspace/`, `.agents/skills`, `guards/`, `githooks/`, `adapters/`, `bin/`
- §3.3: context comes from the `factory-run` launcher, not parent-folder discovery
- §3.7: add `contract_version`, `protected`, `commands`, `agents.*` overrides, HTTPS URLs
- §4.1 status names: the factory status strings
- §4.3: drop `agent-ok`, so `ready-for-agent` is the gate
- §5.1: guard layers (git hooks, adapters, server side)
- §6.2: agent-neutral, adapters for Claude Code and Codex
- §10: mark the tracker (GitHub Issues for the first product) and worktrees (later) as answered for the first product
- a new short section "Workspace contract", linking to `contract/workspace-contract.md`

- [ ] **Step 1:** Make the edits. Each section links to the factory file that owns the fact instead of restating it.
- [ ] **Step 2:** `tests/run.sh`. Expected: PASS. The spec is excluded from nothing, so it must stay free of product terms.
- [ ] **Step 3:** Commit `docs(spec): align spec with phase 0 design`.

### Task 11: Make hold-or-fold-workspace contract-compliant

All work is inside `products/hold-or-fold-workspace` (its own repo) on branch `factory/contract-v1`.

**Files (in the workspace repo):**
- Create: `repos.yaml`
- Modify: `repos/README.md`, `docs/agents/triage-labels.md`, `AGENTS.md`

**Interfaces:**
- Consumes: `validate_workspace` (Task 4).
- **`repos.yaml`:**
  - `contract_version: 1`, `factory_version: v0.1.0`, `product: hold-or-fold`
  - the 9 repos with HTTPS URLs `https://github.com/hualinh1012/<name>.git`, all on `branch: main`
  - `owns` per repo, taken from each `docs/architecture/repos/<short>.md` Purpose and Layout sections
  - `protected` (proposed, confirmed in the PR description): `**/migrations/**`; `hold-or-fold-game-server`: `internal/wallet/**`, `internal/settlement/**`, `internal/auth/**`; `hold-or-fold-infra`: `envs/prod/**`, `**/prod/**`. Adjust the folder names to what each repo design actually shows.
- **`docs/agents/triage-labels.md`:** keep its existing 5 rows. Add rows for the factory statuses `triage` (→ `needs-triage`), `in-progress`, `in-review`, `changes-requested`, `approved`, `needs-human`, and the sizes `size:XS`, `size:S`, `size:M`, `size:L`. Add a note that status labels are exclusive.
- **`repos/README.md`:** keep the Folder/Purpose table and remove its URLs. Replace the per-repo clone block with "From the factory: `bin/bootstrap.sh https://github.com/hualinh1012/hold-or-fold-workspace.git`". Keep one manual fallback line: read `repos.yaml` and clone each.
- **`AGENTS.md`:** add a "Factory" section saying the workspace follows factory contract v1, gets its skills from the factory (no separate Matt Pocock plugin install), and that agents start through `bin/factory-run`.

- [ ] **Step 1:** Run `bin/lib/contract.sh`-based validation on the workspace. Expected: FAIL with `missing: repos.yaml`.
- [ ] **Step 2:** `git -C products/hold-or-fold-workspace switch -c factory/contract-v1`, then write the files above.
- [ ] **Step 3:** Validate again. Expected: exit 0.
- [ ] **Step 4:** Commit in the workspace repo: `feat: adopt development-factory workspace contract v1`.
- [ ] **Step 5:** **Ask the user** before each of these:
  - pushing the branch and opening the PR
  - creating the missing labels on GitHub with `gh label create` (list the exact labels first)

  Do neither without a yes.

### Task 12: Phase 0 exit check and tag

- [ ] **Step 1:** `tests/run.sh` and `NETWORK_TESTS=1 tests/run.sh`. Expected: all PASS.
- [ ] **Step 2:** In a temp dir, clone the factory branch (`git clone -b phase0-scaffold <factory path> f`), run `f/bin/bootstrap.sh https://github.com/hualinh1012/hold-or-fold-workspace.git --ref factory/contract-v1`, and pass `--ref` before merging (requires Task 11's push). Expected: 9 repos cloned and the summary table printed. If the user declined the push, run against the local workspace path instead and say so.
- [ ] **Step 3:** `bin/factory-run --agent claude hold-or-fold-workspace/hold-or-fold-engine -- -p "Name one rule from the factory AGENTS.md, one fact from the workspace AGENTS.md, and list the skills you have whose names are triage, implement, sync-matt-pocock-skills."`. Expected: the answer cites all three. Then, inside that repo, `git push origin main` is blocked by the pre-push hook.
- [ ] **Step 4:** Do the same with `--agent codex` if codex is installed. If not, report it as not verified and name the install command (`npm i -g @openai/codex`).
- [ ] **Step 5:** Show the user the results. With their OK, tag `v0.1.0` on the factory. Pushing the tag and branch is a separate ask.
