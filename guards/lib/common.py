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


def find_repos_yaml(start):
    """Nearest repos.yaml at or above `start`, or None."""
    d = os.path.abspath(start)
    if not os.path.isdir(d):
        d = os.path.dirname(d)
    while True:
        cand = os.path.join(d, "repos.yaml")
        if os.path.isfile(cand):
            return cand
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
    ry = find_repos_yaml(top) if top else None
    if ry and top:
        ws = os.path.dirname(ry)
        rel = os.path.relpath(os.path.realpath(top), os.path.realpath(ws)).split(os.sep)
        try:
            for repo in yaml_json(ry).get("repos") or []:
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
