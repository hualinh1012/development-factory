"""Git host operations the worker and supervisor need (GitHub through `gh`): read a PR, post the
factory verdict, mark ready and merge. Agents never call this; it runs in the worker only."""
import json
import re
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
                       "number,url,state,isDraft,headRefOid,headRefName,baseRefName,mergeable,mergeCommit,files,"
                       "statusCheckRollup,reviews,comments"))
    checks = []
    for c in d.get("statusCheckRollup") or []:
        state = (c.get("conclusion") or c.get("state") or "").upper()
        if c.get("status") and c.get("status") != "COMPLETED" and not c.get("conclusion"):
            state = "PENDING"
        checks.append({"name": c.get("name") or c.get("context"), "state": state})
    return {"number": d.get("number"), "url": d.get("url") or url, "state": (d.get("state") or "").upper(),
            "draft": bool(d.get("isDraft")), "head": d.get("headRefOid"), "base": d.get("baseRefName"),
            "branch": d.get("headRefName"), "mergeable": (d.get("mergeable") or "").upper(),
            "merge_commit": (d.get("mergeCommit") or {}).get("oid"),
            "files": [f.get("path") for f in d.get("files") or []], "checks": checks,
            "reviews": [{"author": (r.get("author") or {}).get("login", ""), "state": r.get("state"),
                         "body": r.get("body", ""), "at": r.get("submittedAt")} for r in d.get("reviews") or []],
            "comments": [{"author": (c.get("author") or {}).get("login", ""), "body": c.get("body", ""),
                          "at": c.get("createdAt")} for c in d.get("comments") or []]}


THREADS = """query($owner: String!, $name: String!, $number: Int!, $after: String) {
  repository(owner: $owner, name: $name) { pullRequest(number: $number) {
    reviewThreads(first: 100, after: $after) { pageInfo { hasNextPage endCursor } nodes {
      isResolved isOutdated path line
      comments(first: 100) { nodes { author { login } body url createdAt } } } }
  } } }"""


LINKED = """query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) { issue(number: $number) {
    timelineItems(first: 100, itemTypes: [CONNECTED_EVENT, CROSS_REFERENCED_EVENT]) { nodes { __typename
      ... on ConnectedEvent { subject { ... on PullRequest { url } } }
      ... on CrossReferencedEvent { willCloseTarget source { ... on PullRequest { url title body } } } } }
  } } }"""


def linked_prs(repo, number):
    """PRs linked to a GitHub issue: connected by a person, naming it in the title, or saying `Refs #n`,
    `Closes #n` and the like. A PR that only mentions the issue doesn't count."""
    owner, name = repo.split("/", 1)
    out = _gh("api", "graphql", "-f", f"query={LINKED}", "-f", f"owner={owner}", "-f", f"name={name}",
              "-F", f"number={number}")
    # GitHub reports willCloseTarget only for PRs into the default branch, so read the keywords too
    ref = rf"(?:{re.escape(repo)})?#{number}\b"
    says = re.compile(rf"\b(?:refs?|ticket|part of|follow-up to|close[sd]?|fix(?:e[sd])?|resolve[sd]?)\b:?\s+{ref}", re.I)
    titled = re.compile(ref, re.I)
    res = []
    try:
        for n in json.loads(out)["data"]["repository"]["issue"]["timelineItems"]["nodes"]:
            p = n.get("subject") or n.get("source") or {}
            if p.get("url") and (n["__typename"] == "ConnectedEvent" or n.get("willCloseTarget")
                                 or says.search(p.get("body") or "")
                                 or titled.search(p.get("title") or "")) and p["url"] not in res:
                res.append(p["url"])
    except (ValueError, KeyError, TypeError) as e:
        raise GitHostError(f"unexpected linked-PR data: {e}")
    return res


def review_threads(url):
    """Every inline review thread on the PR. Raises GitHostError when they can't be read."""
    m = re.match(r"https://github\.com/([^/]+)/([^/]+)/pull/(\d+)", url)
    if not m:
        raise GitHostError(f"not a GitHub PR URL: {url}")
    res, after = [], None
    while True:
        out = _gh("api", "graphql", "-f", f"query={THREADS}", "-f", f"owner={m.group(1)}", "-f", f"name={m.group(2)}",
                  "-F", f"number={m.group(3)}", *(["-f", f"after={after}"] if after else []))
        try:
            data = json.loads(out)["data"]["repository"]["pullRequest"]["reviewThreads"]
            for n in data["nodes"]:
                res.append({"resolved": bool(n.get("isResolved")), "outdated": bool(n.get("isOutdated")),
                            "path": n.get("path"), "line": n.get("line"),
                            "comments": [{"author": (c.get("author") or {}).get("login", ""), "body": c.get("body", ""),
                                          "url": c.get("url"), "at": c.get("createdAt")}
                                         for c in (n.get("comments") or {}).get("nodes") or []]})
            page = data.get("pageInfo") or {}
        except (ValueError, KeyError, TypeError) as e:
            raise GitHostError(f"unexpected review-thread data: {e}")
        if not page.get("hasNextPage"):
            return res
        after = page["endCursor"]


def unresolved_threads(url):
    """Review threads still open on the PR: [{"author", "body"}] of each thread's first comment."""
    firsts = [(t["comments"] or [{"author": "", "body": ""}])[0] for t in review_threads(url) if not t["resolved"]]
    return [{"author": c["author"], "body": c["body"]} for c in firsts]


BAD = {"FAILURE", "ERROR", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE"}


def checks_red(info):
    return [c["name"] or "?" for c in info["checks"] if c["state"] in BAD]


def checks_green(info):
    return bool(info["checks"]) and all(c["state"] in GOOD for c in info["checks"])


def comment(url, body):
    _gh("pr", "comment", url, "--body-file", "-", input=body)


def mark_ready(url):
    _gh("pr", "ready", url)


def merge(url, head):
    _gh("pr", "merge", url, "--squash", "--match-head-commit", head)
