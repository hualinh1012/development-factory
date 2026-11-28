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
