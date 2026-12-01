"""The worker's credentials in local mode. Which account the factory acts as (D §3). With FACTORY_GH_TOKEN set, the worker, the supervisor, the
tracker adapter and the agents they start use that token (a bot account's or an App installation's)
instead of the person's own `gh` login. FACTORY_GITLAB_TOKEN becomes GITLAB_TOKEN (for `glab`) the same way.
A Jira tracker reads FACTORY_JIRA_EMAIL and FACTORY_JIRA_API_TOKEN itself; agents never get them."""
import os
import subprocess
import sys


def apply():
    token = os.environ.pop("FACTORY_GH_TOKEN", None)
    if token:
        os.environ["GH_TOKEN"] = token
    token = os.environ.pop("FACTORY_GITLAB_TOKEN", None)
    if token:
        os.environ["GITLAB_TOKEN"] = token
    cmd = os.environ.pop("FACTORY_SIGNING_KEY_CMD", None)
    if cmd and not os.environ.get("FACTORY_SIGNING_KEY"):
        r = subprocess.run(["bash", "-c", cmd], capture_output=True, text=True)
        if r.returncode != 0 or not r.stdout.strip():
            sys.exit("factory: FACTORY_SIGNING_KEY_CMD gave no key; not running without it")
        os.environ["FACTORY_SIGNING_KEY"] = r.stdout.strip()


def warn_unsigned():
    if not os.environ.get("FACTORY_SIGNING_KEY"):
        print("factory: no signing key, so verdicts and counters are unsigned and L8 will not merge "
              "(docs/architecture/D-technology-architecture.md#signing-key)", file=sys.stderr)
