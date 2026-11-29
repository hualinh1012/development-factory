"""Lockfile-based 3-way sync of factory skills with upstream skill repos.

The factory owns its skill copies: skills/<upstream>/<name> for skills that came from an upstream,
skills/factory/<name> for the factory's own (see bin/link-skills for the flat .agents/skills view).
skills.lock.yaml records, per skill,
which upstream path(s) it came from and at which commit. A merge takes:
    base   = upstream at the locked commit
    ours   = the factory's copy
    theirs = upstream at the new ref
and merges file by file with `git merge-file`. Python 3.9+, stdlib only; needs git and yq.
"""
import argparse
import fnmatch
import json
import os
import shutil
import subprocess
import sys
import tempfile

RANK = {"unchanged": 0, "ours-only": 1, "upstream-only": 2, "merged-clean": 3, "conflict": 4}
FILE_TO_SKILL = {"added-upstream": "upstream-only", "removed-upstream": "upstream-only"}
NO_BUMP = {"conflict", "missing-local", "missing-upstream"}


def run(cmd, cwd=None, check=True, raw=False):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=not raw)
    if check and r.returncode != 0:
        err = r.stderr if not raw else r.stderr.decode(errors="replace")
        sys.exit(f"command failed: {' '.join(cmd)}\n{err}")
    return r


# ---------- lockfile

def load_lock(path):
    if not os.path.exists(path):
        return {"upstreams": {}, "skills": {}}
    out = run(["yq", "-o=json", ".", path]).stdout
    data = json.loads(out or "{}") or {}
    data.setdefault("upstreams", {})
    data["skills"] = data.get("skills") or {}
    return data


def _q(s):
    return json.dumps(s)


def write_lock(path, lock):
    lines = [
        "# Where each factory skill came from. Managed by bin/sync-upstream-skills;",
        "# edit by hand only to detach a skill (sources: []).",
        "upstreams:",
    ]
    for name in sorted(lock["upstreams"]):
        lines.append(f"  {name}:")
        lines.append(f"    repo: {_q(lock['upstreams'][name]['repo'])}")
    lines.append("skills:" if lock["skills"] else "skills: {}")
    for name in sorted(lock["skills"]):
        sources = lock["skills"][name].get("sources") or []
        lines.append(f"  {name}:")
        if not sources:
            lines.append("    sources: []")
            continue
        lines.append("    sources:")
        for s in sources:
            lines.append(f"      - upstream: {s['upstream']}")
            lines.append(f"        path: {_q(s['path'])}")
            lines.append(f"        commit: {s['commit']}")
    with open(path, "w") as fh:
        fh.write("\n".join(lines) + "\n")


# ---------- upstream access

class Upstream:
    def __init__(self, name, lock, tmp):
        env_key = "SKILLSYNC_REPO_" + name.upper().replace("-", "_")
        url = os.environ.get(env_key) or lock["upstreams"].get(name, {}).get("repo")
        if not url:
            sys.exit(f"unknown upstream '{name}' (add it under upstreams: in skills.lock.yaml)")
        self.name = name
        self.dir = os.path.join(tmp, name)
        run(["git", "clone", "-q", "--no-checkout", url, self.dir])

    def resolve(self, ref):
        return run(["git", "rev-parse", f"{ref}^{{commit}}"], cwd=self.dir).stdout.strip()

    def files(self, commit, path):
        """{relpath: bytes} for every file under `path` at `commit`; None if path missing."""
        r = run(["git", "ls-tree", "-r", "--name-only", commit, "--", path], cwd=self.dir)
        names = [n for n in r.stdout.splitlines() if n]
        if not names:
            return None
        out = {}
        for n in names:
            blob = run(["git", "show", f"{commit}:{n}"], cwd=self.dir, raw=True).stdout
            out[os.path.relpath(n, path)] = blob
        return out

    def all_paths(self, commit):
        return run(["git", "ls-tree", "-r", "--name-only", commit], cwd=self.dir).stdout.splitlines()


def local_files(d):
    out = {}
    for base, _, names in os.walk(d):
        for n in names:
            p = os.path.join(base, n)
            with open(p, "rb") as fh:
                out[os.path.relpath(p, d)] = fh.read()
    return out


def merge3(ours, base, theirs):
    """Return (merged_bytes, clean)."""
    with tempfile.TemporaryDirectory() as t:
        paths = []
        for label, data in (("ours", ours), ("base", base), ("theirs", theirs)):
            p = os.path.join(t, label)
            with open(p, "wb") as fh:
                fh.write(data or b"")
            paths.append(p)
        r = subprocess.run(["git", "merge-file", "-p", "-L", "factory", "-L", "base", "-L", "upstream", *paths],
                           capture_output=True)
        if r.returncode < 0 or r.returncode > 127:  # binary or unmergeable: keep ours
            return None, False
        return r.stdout, r.returncode == 0


def file_status(b, o, t):
    """Return (status, new_content or None meaning 'leave as is')."""
    if b == t:
        return ("unchanged" if o == b else "ours-only"), None
    if t is None:
        return "removed-upstream", None
    if o == t:
        return "unchanged", None
    if b is None and o is None:
        return "added-upstream", t
    if o is None:
        return "ours-only", None  # deleted locally; keep it deleted
    if o == b:
        return "upstream-only", t
    if b"\0" in (b or b"") + o + t:
        return "conflict", None  # binary file changed on both sides: keep ours, report
    merged, clean = merge3(o, b, t)
    return ("merged-clean" if clean else "conflict"), merged


def skill_status(file_statuses):
    if not file_statuses:
        return "unchanged"
    mapped = {FILE_TO_SKILL.get(s, s) for s in file_statuses}
    if "conflict" in mapped:
        return "conflict"
    if "merged-clean" in mapped or {"ours-only", "upstream-only"} <= mapped:
        return "merged-clean"
    return max(mapped, key=lambda s: RANK[s])


# ---------- commands

def skill_dir(root, name, entry):
    """Where a skill lives: the group of its first upstream, or `factory` when it has none."""
    sources = (entry or {}).get("sources") or []
    group = sources[0]["upstream"] if sources else "factory"
    return os.path.join(root, "skills", group, name)


def relink(root):
    script = os.path.join(root, "bin", "link-skills")
    if os.path.isfile(script):
        subprocess.run([script], cwd=root, check=False)


def cmd_import(args, root, lock, tmp):
    up = Upstream(args.upstream, lock, tmp)
    commit = up.resolve(args.ref)
    files = up.files(commit, args.path)
    if files is None:
        sys.exit(f"{args.path} not found in {args.upstream}@{commit[:7]}")
    dest = os.path.join(root, "skills", args.upstream, args.as_)
    if os.path.exists(dest):
        sys.exit(f"{dest} already exists")
    for rel, data in files.items():
        p = os.path.join(dest, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "wb") as fh:
            fh.write(data)
    lock["skills"].setdefault(args.as_, {"sources": []})
    lock["skills"][args.as_]["sources"].append({"upstream": args.upstream, "path": args.path, "commit": commit})
    relink(root)
    return {"imported": args.as_, "commit": commit, "files": sorted(files)}


def cmd_merge(args, root, lock, tmp):
    ups = {}
    report = {"skills": {}}
    for name, entry in sorted(lock["skills"].items()):
        sources = entry.get("sources") or []
        if not sources or (args.skill and name not in args.skill):
            continue
        if args.upstream and all(s["upstream"] != args.upstream for s in sources):
            continue
        for s in sources:
            if s["upstream"] not in ups:
                ups[s["upstream"]] = Upstream(s["upstream"], lock, tmp)
        new_commit = {s["upstream"]: ups[s["upstream"]].resolve(args.ref) for s in sources}
        report.setdefault("ref", new_commit[sources[0]["upstream"]])
        local_dir = skill_dir(root, name, entry)
        if not os.path.isdir(local_dir):
            report["skills"][name] = {"status": "missing-local", "files": {}}
            continue
        base, theirs, missing = {}, {}, False
        for s in reversed(sources):  # first source wins on clashes
            up = ups[s["upstream"]]
            b = up.files(s["commit"], s["path"]) or {}
            t = up.files(new_commit[s["upstream"]], s["path"])
            if t is None:
                missing = True
                t = {}
            base.update(b)
            theirs.update(t)
        if missing:
            report["skills"][name] = {"status": "missing-upstream", "files": {}}
            continue
        ours = local_files(local_dir)
        files, writes = {}, {}
        for rel in sorted(set(base) | set(theirs) | set(ours)):
            st, content = file_status(base.get(rel), ours.get(rel), theirs.get(rel))
            files[rel] = st
            if content is not None:
                writes[rel] = content
        status = skill_status(list(files.values()))
        report["skills"][name] = {"status": status, "files": files}
        if args.apply:
            for rel, data in writes.items():
                p = os.path.join(local_dir, rel)
                os.makedirs(os.path.dirname(p), exist_ok=True)
                with open(p, "wb") as fh:
                    fh.write(data)
            if status not in NO_BUMP:
                for s in sources:
                    s["commit"] = new_commit[s["upstream"]]
    return report


def _glob_match(path, glob):
    a, b = path.split("/"), glob.split("/")
    return len(a) == len(b) and all(fnmatch.fnmatchcase(x, y) for x, y in zip(a, b))


def cmd_new(args, root, lock, tmp):
    name = args.upstream or next(iter(lock["upstreams"]), None)
    if not name:
        sys.exit("no upstream configured")
    up = Upstream(name, lock, tmp)
    commit = up.resolve(args.ref)
    known = {s["path"] for e in lock["skills"].values() for s in (e.get("sources") or []) if s["upstream"] == name}
    found = sorted({os.path.dirname(p) for p in up.all_paths(commit) if _glob_match(p, args.glob)})
    return {"upstream": name, "ref": commit, "new": [p for p in found if p not in known]}


def main(argv=None):
    ap = argparse.ArgumentParser(prog="sync-upstream-skills")
    ap.add_argument("--root", default=os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("import")
    p.add_argument("--upstream", required=True)
    p.add_argument("--ref", default="HEAD")
    p.add_argument("--path", required=True)
    p.add_argument("--as", dest="as_", required=True)
    p = sub.add_parser("merge")
    p.add_argument("--upstream")
    p.add_argument("--ref", default="HEAD")
    p.add_argument("--skill", action="append")
    p.add_argument("--apply", action="store_true")
    p = sub.add_parser("new")
    p.add_argument("--upstream")
    p.add_argument("--ref", default="HEAD")
    p.add_argument("--glob", default="skills/*/*/SKILL.md")
    args = ap.parse_args(argv)

    root = os.path.abspath(args.root)
    lock_path = os.path.join(root, "skills.lock.yaml")
    lock = load_lock(lock_path)
    tmp = tempfile.mkdtemp(prefix="skillsync.")
    try:
        result = {"import": cmd_import, "merge": cmd_merge, "new": cmd_new}[args.cmd](args, root, lock, tmp)
        if args.cmd == "import" or (args.cmd == "merge" and args.apply):
            write_lock(lock_path, lock)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
