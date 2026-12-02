"""GitLab through `glab`: the code behind `GitLabHost`."""
import json
import re
import subprocess
from urllib.parse import quote

from .base import GitHost, GitHostError


def _glab(*args, input=None):
    r = subprocess.run(["glab", *args], capture_output=True, text=True, input=input)
    if r.returncode != 0:
        raise GitHostError(f"glab {' '.join(args[:3])} failed: {r.stderr.strip()}")
    return r.stdout


def _json(out):
    """One JSON value, or several concatenated ones (paged arrays are merged into one list)."""
    dec, i, vals = json.JSONDecoder(), 0, []
    out = out or ""
    try:
        while True:
            while i < len(out) and out[i].isspace():
                i += 1
            if i >= len(out):
                break
            v, i = dec.raw_decode(out, i)
            vals.append(v)
    except ValueError as e:
        raise GitHostError(f"unexpected glab output: {e}")
    if len(vals) == 1:
        return vals[0]
    if all(isinstance(v, list) for v in vals):
        return [x for v in vals for x in v]
    raise GitHostError("unexpected glab output")


def _api(path, *extra):
    return _json(_glab("api", *extra, path))


STATES = {"opened": "OPEN", "merged": "MERGED", "closed": "CLOSED", "locked": "CLOSED"}


def _job_state(j):
    """GitLab job status in GitHub's check vocabulary, so the shared GOOD/BAD sets apply."""
    s = j.get("status")
    if s == "success":
        return "SUCCESS"
    if s in ("skipped", "manual"):
        return "SKIPPED"
    if s == "failed":
        return "NEUTRAL" if j.get("allow_failure") else "FAILURE"
    if s == "canceled":
        return "FAILURE"
    return "PENDING"


class GitLabHost(GitHost):
    name = "gitlab"
    GOOD = {"SUCCESS", "NEUTRAL", "SKIPPED"}
    BAD = {"FAILURE", "ERROR", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE"}

    def pr_ref(self, number):
        return f"refs/merge-requests/{number}/head"

    def parse_pr_url(self, url):
        m = re.match(r"https://gitlab\.com/(.+?)/-/merge_requests/(\d+)", url or "")
        return (m.group(1), int(m.group(2))) if m else None

    def canonical_url(self, url):
        m = re.match(r"https://gitlab\.com/.+?/-/merge_requests/\d+", url or "", re.I)
        return m.group(0) if m else None

    def _parse(self, url):
        p = self.parse_pr_url(url)
        if not p:
            raise GitHostError(f"not a GitLab MR URL: {url}")
        return p

    def search_prs(self, repo_path, ref):
        """URLs of the project's MRs (any state) whose source branch or title names `ref`. A key (`EX-12`)
        matches anywhere but as the start of a longer number; a number (`#12`, a GitHub issue) matches only
        `#12` in the title, or a whole branch segment `12` (`12-fix`, `ai/12_x`), never `1.12` or `release-12`."""
        num = re.fullmatch(r"#?(\d+)", str(ref).strip())
        n = num.group(1) if num else None
        out = _glab("mr", "list", "-R", repo_path, "--search", n or ref, "--all", "--output", "json")
        # --search reads titles and descriptions only, so also scan the project's recent MRs for the source branch
        recent = _api(f"projects/{quote(repo_path, safe='')}/merge_requests?state=all&per_page=100&order_by=updated_at")
        if n:
            title_re = re.compile(rf"(?<![\w&])#{n}(?![0-9])")
            branch_re = re.compile(rf"(?:^|/){n}(?:[-_/]|$)")
        else:
            title_re = branch_re = re.compile(rf"(?<![A-Za-z0-9]){re.escape(ref)}(?![0-9])", re.I)
        res = []
        for m in [*_json(out), *recent]:
            if (branch_re.search(m.get("source_branch") or "") or title_re.search(m.get("title") or "")) \
                    and m["web_url"] not in res:
                res.append(m["web_url"])
        return res

    def _discussions(self, path, n):
        return _api(f"projects/{quote(path, safe='')}/merge_requests/{n}/discussions?per_page=100", "--paginate")

    def pr_info(self, url):
        path, n = self._parse(url)
        enc = quote(path, safe="")
        d = _json(_glab("mr", "view", str(n), "-R", path, "--output", "json"))
        checks = []
        pid = (d.get("head_pipeline") or {}).get("id")
        if pid:
            for j in _api(f"projects/{enc}/pipelines/{pid}/jobs?per_page=100", "--paginate"):
                checks.append({"name": j.get("name"), "state": _job_state(j)})
        conflict = d.get("has_conflicts") or d.get("detailed_merge_status") in ("conflict", "need_rebase")
        reviews = [{"author": (a.get("user") or {}).get("username", ""), "state": "APPROVED", "body": "", "at": None}
                   for a in (_api(f"projects/{enc}/merge_requests/{n}/approvals") or {}).get("approved_by") or []]
        reviews += [{"author": (r.get("user") or {}).get("username", ""), "state": "CHANGES_REQUESTED", "body": "", "at": None}
                    for r in _api(f"projects/{enc}/merge_requests/{n}/reviewers") if r.get("state") == "requested_changes"]
        comments = []
        for disc in self._discussions(path, n):
            notes = disc.get("notes") or []
            if not notes or notes[0].get("resolvable"):
                continue
            for c in notes:
                if not c.get("system"):
                    comments.append({"author": (c.get("author") or {}).get("username", ""), "body": c.get("body", ""),
                                     "at": c.get("created_at")})
        files = [f.get("new_path") for f in _api(f"projects/{enc}/merge_requests/{n}/diffs?per_page=100", "--paginate")]
        return {"number": d.get("iid", n), "url": d.get("web_url") or url, "state": STATES.get(d.get("state"), ""),
                "draft": bool(d.get("draft")), "head": d.get("sha"), "base": d.get("target_branch"),
                "branch": d.get("source_branch"), "mergeable": "CONFLICTING" if conflict else "MERGEABLE",
                "merge_commit": d.get("merge_commit_sha") or d.get("squash_commit_sha"),
                "files": files, "checks": checks, "reviews": reviews, "comments": comments}

    def review_threads(self, url):
        """Every resolvable discussion on the MR. Raises GitHostError when they can't be read."""
        path, n = self._parse(url)
        res = []
        try:
            for disc in self._discussions(path, n):
                notes = disc.get("notes") or []
                if not notes or not notes[0].get("resolvable"):
                    continue
                pos = notes[0].get("position") or {}
                res.append({"resolved": all(c.get("resolved") for c in notes if c.get("resolvable")),
                            "outdated": False, "path": pos.get("new_path"), "line": pos.get("new_line"),
                            "comments": [{"author": (c.get("author") or {}).get("username", ""), "body": c.get("body", ""),
                                          "url": None, "at": c.get("created_at")}
                                         for c in notes if not c.get("system")]})
        except (AttributeError, TypeError) as e:
            raise GitHostError(f"unexpected review-thread data: {e}")
        return res

    def comment(self, url, body):
        path, n = self._parse(url)
        _glab("api", "-X", "POST", f"projects/{quote(path, safe='')}/merge_requests/{n}/notes",
              "-H", "Content-Type: application/json", "--input", "-", input=json.dumps({"body": body}))

    def mark_ready(self, url):
        path, n = self._parse(url)
        _glab("mr", "update", str(n), "-R", path, "--ready")

    def merge(self, url, head):
        path, n = self._parse(url)
        _glab("mr", "merge", str(n), "-R", path, "--squash", "--sha", head, "--yes")
