"""Git host operations the worker and supervisor need (GitHub through `gh`): read a PR, post the
factory verdict, mark ready and merge. Agents never call this; it runs in the worker only."""
import json
import subprocess

GOOD = {"SUCCESS", "NEUTRAL", "SKIPPED"}


class GitHostError(Exception):
    pass


def _gh(*args, input=None):
    r = subprocess.run(["gh", *args], capture_output=True, text=True, input=input)
    if r.returncode != 0:
        raise GitHostError(f"gh {' '.join(args[:3])} failed: {r.stderr.strip()}")
    return r.stdout


def pr_info(url):
    d = json.loads(_gh("pr", "view", url, "--json",
                       "number,url,state,isDraft,headRefOid,baseRefName,files,statusCheckRollup,reviews,comments"))
    checks = []
    for c in d.get("statusCheckRollup") or []:
        state = (c.get("conclusion") or c.get("state") or "").upper()
        if c.get("status") and c.get("status") != "COMPLETED" and not c.get("conclusion"):
            state = "PENDING"
        checks.append({"name": c.get("name") or c.get("context"), "state": state})
    return {"number": d.get("number"), "url": d.get("url") or url, "state": (d.get("state") or "").upper(),
            "draft": bool(d.get("isDraft")), "head": d.get("headRefOid"), "base": d.get("baseRefName"),
            "files": [f.get("path") for f in d.get("files") or []], "checks": checks,
            "reviews": [{"author": (r.get("author") or {}).get("login", ""), "state": r.get("state"),
                         "body": r.get("body", ""), "at": r.get("submittedAt")} for r in d.get("reviews") or []],
            "comments": [{"author": (c.get("author") or {}).get("login", ""), "body": c.get("body", ""),
                          "at": c.get("createdAt")} for c in d.get("comments") or []]}


def checks_green(info):
    return bool(info["checks"]) and all(c["state"] in GOOD for c in info["checks"])


def comment(url, body):
    _gh("pr", "comment", url, "--body-file", "-", input=body)


def mark_ready(url):
    _gh("pr", "ready", url)


def merge(url, head):
    _gh("pr", "merge", url, "--squash", "--match-head-commit", head)
