---
name: factory-get-ready
description: "Get this machine ready to run the factory: interview the factory owner, install the missing tools, and set up the git host, tracker and signing-key access the enabled products need. Use when asked to get ready, set up or fix this machine for the factory, or when factory-doctor says not ready."
---

# Factory get ready

Runs after `product-onboard`, before `factory-run`. You run as an **interview** with the factory owner in a chat, never as a pipeline step. You end with:

- `bin/factory-doctor` printing `ready` for every product the owner chose
- a playback of what was installed and set up, and where

The machine is the owner's. Everything that changes it waits for their yes: installing a package, logging in, storing a secret, editing a shell startup file, changing a repo's git config, enabling a product. You change nothing in the factory repo or a product's files.

## Secrets

The owner types every secret into their own terminal, never into the chat: give them the command and have them run it with a `!` prefix (for example `! secret-tool store --label='factory jira token' service factory-jira-token`), so the value goes straight into the store. You never echo, print, read back or write a secret into a file yourself, and you never read `.env*`, `*.pem` or `*.key` files. You check a secret only through `bin/factory-doctor`, which prints none.

## Steps

### 1. Recon, read-only

- `bin/factory-doctor --json`: what already passes, and every `fail` and `warn` with its fix
- `bin/factory-catalog list`: the products, and which are enabled
- for each enabled product, from `.factory/repos.yaml`: the tracker type, and each repo's git host
- the machine: OS (`uname -s`, and `/etc/os-release` or `sw_vers`), WSL (`/proc/version`), package managers (`brew`, `apt-get`, `dnf`, `snap`), the login shell (`$SHELL`), secret stores (`security` on macOS; `secret-tool` or `pass` on Linux), an SSH key the git host accepts (`ssh -T git@github.com`, `ssh -T git@gitlab.com`)
- what is already exported: test only whether each `FACTORY_*` variable is set (`[[ -n ${VAR+x} ]]`), never its value

*Done when* every topic in [the interview](INTERVIEW.md) has a recommendation drawn from recon, or "nothing to do".

### 2. Interview

Run [the interview](INTERVIEW.md) a round at a time: Round A (scope), Round B (tools), Round C (access), Round D (secrets and shell), then the playback. Skip a question that recon has already settled: state the answer and its source as one numbered line for the owner to confirm.

*Done when* every question has an answer or "skip" from the owner, **and** the owner has confirmed the playback.

### 3. Set up

Do the playback's items in this order, one at a time, showing each command before you run it:

1. installs (Round B)
2. product repos: clones (`bin/bootstrap.sh <workspace-git-url>`) and `core.hooksPath`
3. git host logins and tokens, tracker credentials, the signing key (Round C), stored as Round D chose
4. the loader file and the shell startup line (Round D)

A command that needs the owner's password, a browser or a secret is theirs to run: give it to them with the `!` prefix and wait. When one fails, show its output and ask whether to retry, take the other option, or skip.

*Done when* every playback item is done, or skipped with the owner's OK.

### 4. Verify

In a new shell that loads the owner's setup (`bash -lc` or `zsh -lc` with the startup line, or `source` of the loader file first), run `bin/factory-doctor` for the chosen products and agents, online.

*Done when* it prints `ready`. Every remaining `warn` is one the owner chose to keep, such as no `gitleaks`.

### 5. Hand over

End with:

- what was installed, logged in and stored, and where (secret names, never values)
- how a new terminal gets the setup (the startup line, or `source <loader>`)
- what only the owner can do: a bot account or GitHub App the owner still has to create, branch protection on the products' default branches, sharing the signing key with every other machine and ops repo that works on the same product
- the remaining `warn` lines
- a pointer at `factory-run`
