"""Jira Cloud through REST v2 (wiki-markup string bodies; v3 uses ADF).
Labels are the factory's state (BR-15). A product may opt in to the factory *writing* the issue's
workflow status as a mirror of the factory status (the labels doc's third column), which the factory
never reads back. Ticket ids are issue keys (`EX-123`).

repos.yaml:
  tracker:
    type: jira
    site: https://example.atlassian.net
    project: EX
    issue_type: Task                         # optional: the type of issues the factory creates
    intake: 'sprint in openSprints()'        # optional: JQL ANDed onto L1's queue only
    close: {done: Done, wontfix: "Won't Do"} # optional: transition or target status names; unset or {}
                                             #   = a person closes, the factory only labels

Comments: the factory writes Markdown; this tracker converts it to wiki markup and moves the factory
markers out of the body into the comment's `factory` property, where people never see them (checked by
tests/manual/jira-property-roundtrip.py). Reads put them back at the end of the body, so callers parse
markers the same way on every tracker. Comments written before this, with markers in the body (some
wrapped in {noformat}), read unchanged.

Credentials: FACTORY_JIRA_EMAIL and FACTORY_JIRA_API_TOKEN (basic auth). Agents never get them.
"""
import base64
import json
import os
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

from .. import wiki
from .base import Tracker, TrackerError

PROP = "factory"     # the comment property that holds a comment's factory markers

LIST_FIELDS = ["summary", "labels", "status", "created", "updated", "parent"]
PAGE = 100
TRIES = 3
MAX_WAIT = 30
NOT_PLANNED = {"won't do", "duplicate"}

_MARKER = re.compile(r"<!--\s*factory:.*?-->", re.S)
_WRAPPED = re.compile(r"\{noformat\}\r?\n(<!--\s*factory:.*?-->)\r?\n\{noformat\}", re.S)


def split(text):
    """(wiki body without markers, [markers]). A comment needs a body, so a markers-only one gets a line."""
    found = _MARKER.findall(text or "")
    body = wiki.convert(_MARKER.sub("", text or "").strip())
    return body or "_(factory bookkeeping)_", found


def unwrap(text):
    return _WRAPPED.sub(r"\1", text) if text else text


def _iso(s):
    """Jira's `2020-01-01T00:00:00.000+0000` → `2020-01-01T00:00:00Z` (UTC)."""
    if not s:
        return s
    try:
        return datetime.strptime(s, "%Y-%m-%dT%H:%M:%S.%f%z").astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except ValueError:
        return s


def _q(v):
    """A JQL string literal."""
    return '"' + str(v).replace("\\", "\\\\").replace('"', '\\"') + '"'


class JiraTracker(Tracker):
    def __init__(self, ws):
        super().__init__(ws)
        cfg = ws.tracker_cfg
        self.site = (cfg.get("site") or "").rstrip("/")
        self.project = cfg.get("project")
        if not self.site or not self.project:
            raise TrackerError("tracker.site and tracker.project are required for a jira tracker")
        self.issue_type = cfg.get("issue_type") or "Task"
        proj = str(self.project)
        self._proj = proj if re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*", proj) else _q(proj)

    @property
    def closes(self):
        """Only when `close` names transitions: unset means a person closes, as `{}` does (a Jira
        workflow's Done transitions are the product's own)."""
        return bool(self.ws.workflow["close"])

    def ref(self, tid):
        return str(tid)

    # ---- HTTP
    def _auth(self):
        email, token = os.environ.get("FACTORY_JIRA_EMAIL"), os.environ.get("FACTORY_JIRA_API_TOKEN")
        if not email or not token:
            raise TrackerError("set FACTORY_JIRA_EMAIL and FACTORY_JIRA_API_TOKEN")
        return "Basic " + base64.b64encode(f"{email}:{token}".encode()).decode()

    def _req(self, method, path, body=None, query=None):
        url = f"{self.site}/rest/api/2/{path}"
        if query:
            url += "?" + urllib.parse.urlencode(query)
        data = json.dumps(body).encode() if body is not None else None
        headers = {"Authorization": self._auth(), "Accept": "application/json"}
        if data is not None:
            headers["Content-Type"] = "application/json"
        for attempt in range(TRIES):
            req = urllib.request.Request(url, data=data, method=method, headers=headers)
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    raw = r.read()
                return json.loads(raw) if raw.strip() else None
            except urllib.error.HTTPError as e:
                if e.code == 429 and attempt < TRIES - 1:
                    try:
                        wait = float(e.headers.get("Retry-After") or 5)
                    except ValueError:
                        wait = 5
                    time.sleep(min(max(wait, 0), MAX_WAIT))
                    continue
                raise TrackerError(f"jira {method} {path} failed: HTTP {e.code} {_errors(e)}") from None
            except urllib.error.URLError as e:
                raise TrackerError(f"jira {method} {path} failed: {e.reason}") from None
        raise TrackerError(f"jira {method} {path} failed: rate limited")  # pragma: no cover

    def _search(self, jql, fields, limit=500):
        """Enhanced search (`search/jql`, which replaces `search` on Jira Cloud), paged by token."""
        out, token = [], None
        while len(out) < limit:
            body = {"jql": jql, "fields": fields, "maxResults": min(PAGE, limit - len(out))}
            if token:
                body["nextPageToken"] = token
            r = self._req("POST", "search/jql", body) or {}
            out += r.get("issues") or []
            token = r.get("nextPageToken")
            if r.get("isLast", True) or not token:
                break
        return out[:limit]

    def _norm(self, i):
        f = i.get("fields") or {}
        cat = ((f.get("status") or {}).get("statusCategory") or {}).get("key")
        return {"id": i["key"], "title": f.get("summary") or "", "labels": list(f.get("labels") or []),
                "state": "closed" if cat == "done" else "open",
                "created_at": _iso(f.get("created")), "updated_at": _iso(f.get("updated")),
                "body": unwrap(f.get("description")), "url": f"{self.site}/browse/{i['key']}",
                "parent": (f.get("parent") or {}).get("key")}

    @staticmethod
    def _comment_obj(c):
        props = {p.get("key"): p.get("value") for p in c.get("properties") or []}
        found = [m for m in (props.get(PROP) or {}).get("markers") or [] if isinstance(m, str)]
        body = unwrap(c.get("body") or "")
        if found:
            body = body.rstrip() + "\n" + "\n".join(found)
        return {"id": str(c["id"]), "body": body, "author": (c.get("author") or {}).get("displayName", ""),
                "created_at": _iso(c.get("created"))}

    # ---- primitives
    def _list_open(self, label=None, limit=500, extra=None):
        jql = f"project = {self._proj} AND statusCategory != Done"
        if label:
            jql += f" AND labels = {_q(label)}"
        if extra:
            jql += f" AND ({extra})"
        return [self._norm(i) for i in self._search(jql + " ORDER BY created ASC", LIST_FIELDS, limit)]

    def _list_intake(self):
        return self._list_open(extra=self.ws.workflow["intake"])

    def _list_closed(self, limit):
        jql = f"project = {self._proj} AND statusCategory = Done ORDER BY updated DESC"
        out = []
        for i in self._search(jql, LIST_FIELDS + ["resolution"], limit):
            res = ((i.get("fields") or {}).get("resolution") or {}).get("name") or ""
            out.append(dict(self._norm(i), close_reason="not_planned" if res.lower() in NOT_PLANNED else "completed"))
        return out

    def _search_body(self, text):
        jql = f"project = {self._proj} AND statusCategory != Done AND text ~ {_q(_q(text))}"
        return [self._norm(i) for i in self._search(jql, LIST_FIELDS, 50)]

    def _get(self, tid):
        i = self._req("GET", f"issue/{tid}", query={"fields": "summary,description,labels,status,created,updated,parent"})
        t = self._norm(i)
        raw = []
        while True:   # the comment list, not the issue's comment field: only it expands properties
            page = self._req("GET", f"issue/{tid}/comment",
                             query={"startAt": len(raw), "maxResults": PAGE, "expand": "properties"}) or {}
            raw += page.get("comments") or []
            if not page.get("comments") or len(raw) >= page.get("total", 0):
                break
        t["comments"] = [self._comment_obj(c) for c in raw]
        return t

    def _add_label(self, tid, label):
        self._req("PUT", f"issue/{tid}", {"update": {"labels": [{"add": label}]}})

    def _remove_label(self, tid, label):
        self._req("PUT", f"issue/{tid}", {"update": {"labels": [{"remove": label}]}})

    def _comment(self, tid, body):
        text, found = split(body)
        req = {"body": text}
        if found:
            req["properties"] = [{"key": PROP, "value": {"v": 1, "markers": found}}]
        return str(self._req("POST", f"issue/{tid}/comment", req)["id"])

    def _delete_comment(self, tid, cid):
        self._req("DELETE", f"issue/{tid}/comment/{cid}")

    def _create(self, title, body, labels):
        r = self._req("POST", "issue", {"fields": {
            "project": {"key": self.project}, "summary": title, "description": wiki.convert(body),
            "labels": list(labels), "issuetype": {"name": self.issue_type}}})
        return r["key"]

    # ---- workflow: transitions
    def _transition(self, tid, want, by_name=False, allow_done=False):
        """POST the transition leading to status `want` (or, with by_name, also one named `want`).
        Returns False when there is none. A transition into a Done-category status is refused unless
        `allow_done`: the factory reads a Done-category issue as closed, so only `done`/`wontfix` may land
        there, or the mirror would feed back into the factory's state."""
        w = want.strip().lower()
        ts = (self._req("GET", f"issue/{tid}/transitions") or {}).get("transitions") or []
        t = next((t for t in ts if ((t.get("to") or {}).get("name") or "").lower() == w), None)
        if t is None and by_name:
            t = next((t for t in ts if (t.get("name") or "").lower() == w), None)
        if t is None:
            return False
        if not allow_done and (((t.get("to") or {}).get("statusCategory") or {}).get("key")) == "done":
            raise TrackerError(f"'{want}' is in Jira's Done category, which the factory reads as closed; "
                               f"only `done` and `wontfix` may map to it")
        self._req("POST", f"issue/{tid}/transitions", {"transition": {"id": t["id"]}})
        return True

    def _status(self, tid):
        return ((self._req("GET", f"issue/{tid}", query={"fields": "status"}).get("fields") or {})
                .get("status") or {})

    def _mirror(self, tid, status):
        want = self.ws.tracker_status[status]
        if (self._status(tid).get("name") or "").lower() == want.strip().lower():
            return
        if not self._transition(tid, want, allow_done=status in ("done", "wontfix")):
            raise TrackerError(f"no workflow transition from its current status to '{want}'")

    def _close(self, tid, status):
        name = (self.ws.workflow["close"] or {}).get(status)
        if not name:
            self.mirror_log.append(f"{tid} left open in Jira: tracker.close names no transition for `{status}`")
            return
        if ((self._status(tid).get("statusCategory") or {}).get("key")) == "done":
            return
        try:
            if self._transition(tid, str(name), by_name=True, allow_done=True):
                return
            why = f"no transition '{name}'"
        except TrackerError as e:
            why = str(e)
        self.mirror_log.append(f"{tid} left open in Jira for `{status}`: {why}")

    # ---- labels: Jira creates a label the first time it is set, but refuses spaces
    def _ensure_label(self, label):
        pass

    def ensure_labels(self):
        bad = sorted({lb for lb in self.ws.labels.values() if re.search(r"\s", lb)})
        if bad:
            raise TrackerError("Jira labels can't contain spaces: " + ", ".join(f"'{b}'" for b in bad)
                               + f" (fix {self.ws.labels_doc})")
        return super().ensure_labels()


def _errors(e):
    try:
        d = json.loads(e.read() or b"{}")
        return "; ".join(list(d.get("errorMessages") or []) + [f"{k}: {v}" for k, v in (d.get("errors") or {}).items()])
    except Exception:  # noqa: BLE001
        return ""
