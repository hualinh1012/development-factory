# The get-ready interview

Four rounds of numbered questions in the `grilling` format, one round per message. Each question carries:

- its **options**, your recommended one first and marked "(recommended)", with the recon finding behind it
- whether the owner may pick **one** or **several**
- in one line, **what the answer changes** on this machine

When the agent has a multiple-choice question tool, ask through it, up to four questions per call; otherwise number the options so the owner can answer "A2: 1, 3". Every question also takes "skip" and the owner's own words.

## Round A: scope

| # | Ask | Options | Pick | Recommend from |
|---|---|---|---|---|
| A1 | Which products to get ready | Each onboarded product from `bin/factory-catalog list`; a disabled one is enabled only on this answer | several | The enabled ones |
| A2 | How the factory will run on this machine | Chat (`factory-run` skill) · terminal (`bin/factory-up`, left running) · both | one | Chat: local mode is the primary mode ([D §7](../../../docs/architecture/D-technology-architecture.md#7-capacity-and-cost)). Automation mode runs from a factory ops repo (`bin/factory-ops-render`), not this machine: say so and leave it out |
| A3 | Which coding agents the steps use | One per folder in `adapters/` (claude, codex) | several | The CLIs already installed; `FACTORY_AGENT` if set |

## Round B: tools

Recommend only what the doctor or recon found missing; say "nothing to do" for the rest.

| # | Ask | Options | Pick | Recommend from |
|---|---|---|---|---|
| B1 | Install the missing required tools (git ≥ 2.30, python3 ≥ 3.9, yq v4, jq; `gh` for a GitHub tracker or host; `glab` for a GitLab host; the A3 agent CLIs) | One line per missing tool, with the exact command for this OS | several | The OS's package manager (`brew` on macOS; `apt-get`, `dnf` or `snap` on Linux and WSL). `yq` must be mikefarah's v4: the python `yq` some distributions ship fails the doctor; when the package manager has only that one, install the release binary into `~/.local/bin`. `gh` on Debian and Ubuntu comes from GitHub's own apt repository. Agent CLIs: the adapter's `agent_install_hint` (`adapters/<agent>/profile.sh`) |
| B2 | Install the optional tools | `gitleaks` (stronger secret scanning in the git hooks) · none | several | `gitleaks` when the package manager has it |
| B3 | Where installs may write | System-wide with `sudo` · user-only (`~/.local/bin`, Homebrew) | one | User-only when it covers every tool in B1 |

## Round C: access

Ask only about the hosts and trackers the A1 products use.

| # | Ask | Options | Pick | Recommend from |
|---|---|---|---|---|
| C1 | Which account the factory acts as on each git host | Your own login (`gh auth login`, `glab auth login`) · a bot account's token (`FACTORY_GH_TOKEN`, `FACTORY_GITLAB_TOKEN`, with the permissions in [D §3](../../../docs/architecture/D-technology-architecture.md#3-identity-and-access)) | one per host | Your own login for a person trying the factory; a bot token when others review the factory's PRs, so its work is told apart from yours |
| C2 | How git reaches each host | SSH (a key the host already accepts) · HTTPS through the CLI's credential helper (`gh auth setup-git`) | one per host | SSH when `ssh -T` succeeded, else HTTPS |
| C3 | Jira credentials (Jira trackers only) | Your own Atlassian account · a bot user's account. Either way an API token from `https://id.atlassian.com/manage-profile/security/api-tokens`, as `FACTORY_JIRA_EMAIL` and `FACTORY_JIRA_API_TOKEN` | one | Read the product's `tracker.intake`: a filter on `currentUser()` takes the tickets assigned to the token's owner, so recommend the account those tickets are assigned to |
| C4 | The signing key that signs the pipeline's markers ([D §3, Signing key](../../../docs/architecture/D-technology-architecture.md#signing-key)) | Generate a new key (`openssl rand -hex 32`) · bring the key another machine or ops repo already uses on these products · skip (verdicts unsigned, L8 never merges) | one | Bring the existing key when any other machine works on the same products, since every machine needs the same one; else generate |
| C5 | Repos the doctor flagged: not cloned, or `core.hooksPath` not pointing at the factory's `githooks/` | Fix each one (`bin/bootstrap.sh <workspace-git-url>`; `git -C <repo> config core.hooksPath <factory>/githooks`) · skip | several | Fix all: the git hooks are the guardrail every agent and person passes. When the old value was a hook manager's (husky's `.husky/_`), say that its hooks stop running locally while CI still runs them, and that the hook manager's install script (husky's `prepare`) sets the old value back, so the doctor will flag it again after an install |

## Round D: secrets and shell

| # | Ask | Options | Pick | Recommend from |
|---|---|---|---|---|
| D1 | Where secrets live | macOS keychain (`security add-generic-password -s <name> -w`) · Linux keyring (`secret-tool store --label=<label> service <name>`) · `pass` · a file `~/.config/factory/secrets.env`, mode 600 | one | The OS's keyring when recon found it; the file only when there is none, and say it is the weakest |
| D2 | How a shell gets them | A loader `~/.config/factory/env.sh` that exports each variable from the store (`export FACTORY_JIRA_API_TOKEN="$(secret-tool lookup service factory-jira-token)"`; the signing key as `FACTORY_SIGNING_KEY_CMD`, so the worker reads it only when it starts), plus one line in the login shell's startup file that sources it · the loader only, sourced by hand before a factory session | one | Loader plus startup line for a machine that runs the factory often |
| D3 | Names for the stored secrets | `factory-signing-key`, `factory-jira-token`, `factory-gh-token`, `factory-gitlab-token` · the owner's own names | one | The defaults; the signing key's name matches [D §3](../../../docs/architecture/D-technology-architecture.md#signing-key) |

## Playback

One numbered list, in the order step 3 runs it: each install, repo fix, login, stored secret (name and store, never a value), the loader's lines with the secret lookups as written, and the startup file and the line added to it. Plus the products to enable from A1. The owner confirms it or corrects it line by line.
