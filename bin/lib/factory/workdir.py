"""Run folders: every run that needs a repo gets its own git worktree, so runs never share a checkout,
never test a stale branch and never leave files behind in the product tree."""
import os
import subprocess
import time


class WorkdirError(Exception):
    """The run's checkout could not be prepared; the run is released and tried again."""


def git(d, *args, check=True):
    r = subprocess.run(["git", "-C", d, *args], capture_output=True, text=True)
    if check and r.returncode != 0:
        raise WorkdirError(f"git {' '.join(args[:2])} failed in {d}: {r.stderr.strip()}")
    return r.stdout.strip() if r.returncode == 0 else ""


def _fetch(repo, refspec):
    for attempt in range(3):           # parallel runs can collide on a ref lock
        try:
            return git(repo, "fetch", "-q", "origin", refspec)
        except WorkdirError:
            if attempt == 2:
                raise
            time.sleep(1)


def resolve(repo, branch, pr_number=None, pr_ref=None):
    """The commit a run starts from: the PR's head when `pr_number` is given (fetched from `pr_ref`, default
    GitHub's `refs/pull/<n>/head`), else the tip of `branch`.
    Fails when origin can't be read; without an origin, the local branch (or HEAD) is used."""
    if not git(repo, "remote", "get-url", "origin", check=False):
        return git(repo, "rev-parse", "-q", "--verify", f"refs/heads/{branch}", check=False) \
            or git(repo, "rev-parse", "HEAD")
    if pr_number:
        ref = f"refs/factory/pull/{pr_number}"
        _fetch(repo, f"+{pr_ref or f'refs/pull/{pr_number}/head'}:{ref}")
        return git(repo, "rev-parse", ref)
    _fetch(repo, f"+refs/heads/{branch}:refs/remotes/origin/{branch}")
    return git(repo, "rev-parse", f"refs/remotes/origin/{branch}")


def add(repo, path, sha):
    git(repo, "worktree", "prune")
    git(repo, "worktree", "add", "-q", "--detach", path, sha)
    return os.path.realpath(path)


def remove(repo, path):
    git(repo, "worktree", "remove", "--force", path, check=False)
    git(repo, "worktree", "prune", check=False)
