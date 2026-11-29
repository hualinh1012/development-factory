"""Shared helpers for factory guards. Python 3.9+, stdlib only."""
import json
import os
import re
import subprocess
import sys

ALLOW = 0
DENY = 2


def deny(reason):
    print(f"factory guard: {reason}", file=sys.stderr)
    sys.exit(DENY)


def main_checkout_path(path):
    """`path` as it would be in the repo's main checkout. Factory runs work in linked worktrees outside
    the workspace; the rules that apply are those of the workspace the main checkout sits in."""
    path = os.path.realpath(path)
    d = path
    while not os.path.isdir(d):
        d = os.path.dirname(d)
    # inside a git hook GIT_DIR and friends would make rev-parse answer for the hook's repo and cwd
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    r = subprocess.run(["git", "-C", d, "rev-parse", "--show-toplevel", "--git-dir", "--git-common-dir"],
                       capture_output=True, text=True, env=env)
    lines = r.stdout.splitlines()
    if r.returncode != 0 or len(lines) != 3:
        return path
    top = os.path.realpath(lines[0])
    gitdir, common = (os.path.realpath(os.path.join(d, x)) for x in lines[1:])
    if gitdir == common or os.path.basename(common) != ".git":
        return path
    return os.path.normpath(os.path.join(os.path.dirname(common), os.path.relpath(path, top)))


FACTORY_DIR = ".factory"     # a product's factory files; a product without it is not onboarded


def factory_file(ws, name):
    """A workspace's factory file. Python's one lookup for where they live (bash: bin/lib/contract.sh)."""
    return os.path.join(ws, FACTORY_DIR, name)


def find_workspace(start):
    """Nearest folder at or above `start` that is an onboarded workspace, or None."""
    d = os.path.abspath(start)
    if not os.path.isdir(d):
        d = os.path.dirname(d)
    while True:
        if os.path.isfile(factory_file(d, "repos.yaml")):
            return d
        parent = os.path.dirname(d)
        if parent == d:
            return None
        d = parent


def yaml_json(path):
    out = subprocess.run(["yq", "-o=json", ".", path], capture_output=True, text=True, check=True)
    return json.loads(out.stdout or "null") or {}


def _glob_to_regex(glob):
    """`**` matches zero or more path segments, `*` and `?` stay within one segment."""
    i, out = 0, ""
    while i < len(glob):
        if glob.startswith("**/", i):
            out += "(?:.*/)?"
            i += 3
        elif glob.startswith("**", i):
            out += ".*"
            i += 2
        elif glob[i] == "*":
            out += "[^/]*"
            i += 1
        elif glob[i] == "?":
            out += "[^/]"
            i += 1
        else:
            out += re.escape(glob[i])
            i += 1
    return re.compile("^" + out + "$")


def glob_match(relpath, globs):
    return next((g for g in globs if _glob_to_regex(g).match(relpath)), None)


def _git(repo_dir, *args):
    r = subprocess.run(["git", "-C", repo_dir, *args], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else ""


def default_branches(repo_dir, remote="origin"):
    """Branches no one may push to directly in `repo_dir` when pushing to `remote`.

    All of: the remote's recorded HEAD, and the repo's `branch` and `release_branch` in the
    workspace repos.yaml. When none is known, fail closed with both common defaults.
    """
    branches = set()
    if remote and "/" not in remote and ":" not in remote:
        ref = _git(repo_dir, "symbolic-ref", "--short", f"refs/remotes/{remote}/HEAD")
        if ref.startswith(remote + "/"):
            branches.add(ref[len(remote) + 1:])
    top = _git(repo_dir, "rev-parse", "--show-toplevel")
    top = main_checkout_path(top) if top else top
    ws = find_workspace(top) if top else None
    if ws:
        rel = os.path.relpath(os.path.realpath(top), os.path.realpath(ws)).split(os.sep)
        try:
            for repo in yaml_json(factory_file(ws, "repos.yaml")).get("repos") or []:
                if (len(rel) == 2 and rel[0] == "repos" and repo.get("name") == rel[1]) or \
                        (rel == ["."] and repo.get("path") == "."):
                    branches.update(b for b in (repo.get("branch"), repo.get("release_branch"))
                                    if isinstance(b, str) and b)
        except Exception:
            pass
    return branches or {"main", "master"}


def as_list(v):
    if v is None:
        return []
    return [v] if isinstance(v, str) else list(v)
