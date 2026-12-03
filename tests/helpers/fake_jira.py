#!/usr/bin/env python3
"""A fake Jira Cloud REST v2 server for the Jira tracker tests. Usage: fake_jira.py PORT DATA_DIR

State lives in DATA_DIR and is re-read on every request, so a test can change it between calls:
  issues.json       list of {"key", "summary", "description", "labels", "status", "category"
                    ("new"|"indeterminate"|"done"), "resolution", "created", "updated",
                    "comments": [{"id", "body", "author", "created"}]}
  transitions.json  list of {"id", "name", "to", "category"}, offered on every issue whose status is
                    not already `to` (default none)
  intake.json       {"<raw JQL clause>": [keys]}: how a parenthesised clause of the search filters
Search is the enhanced `POST /rest/api/2/search/jql` (paged by nextPageToken, isLast) and understands only `project = X`, `statusCategory = Done` / `!= Done`, `labels = "x"`,
`text ~ "..."`, a `(<raw clause>)` looked up in intake.json, joined by AND, and `ORDER BY`.
Every request is appended to DATA_DIR/requests.log as `METHOD PATH BODY`. Requests without basic auth
get 401. DATA_DIR/started is written once the port is bound. The server exits after 300 s idle.
"""
import json
import os
import re
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PORT, DATA = int(sys.argv[1]), sys.argv[2]
LOCK = threading.Lock()
IDLE = [0]


def load(name, default):
    p = os.path.join(DATA, name)
    return json.load(open(p)) if os.path.exists(p) else default


def save(issues):
    json.dump(issues, open(os.path.join(DATA, "issues.json"), "w"), indent=1)


def split_and(jql):
    """Top-level ` AND ` parts (parentheses kept together)."""
    parts, depth, cur, i = [], 0, "", 0
    while i < len(jql):
        ch = jql[i]
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        if depth == 0 and jql[i:i + 5] == " AND ":
            parts.append(cur.strip()); cur = ""; i += 5
            continue
        cur += ch; i += 1
    parts.append(cur.strip())
    return [p for p in parts if p]


def unquote(v):
    v = v.strip()
    if v.startswith('"'):
        return json.loads(v)
    return v


def matcher(jql):
    jql = re.split(r"\s+ORDER BY\s+", jql, flags=re.I)[0]
    tests = []
    for c in split_and(jql):
        m = re.fullmatch(r"project\s*=\s*(.+)", c)
        if m:
            tests.append(lambda i, k=unquote(m.group(1)): i["key"].split("-")[0] == k); continue
        m = re.fullmatch(r"statusCategory\s*(!=|=)\s*Done", c)
        if m:
            tests.append(lambda i, neg=m.group(1) == "!=": (i.get("category", "new") == "done") != neg); continue
        m = re.fullmatch(r"labels\s*=\s*(.+)", c)
        if m:
            tests.append(lambda i, lb=unquote(m.group(1)): lb in i.get("labels", [])); continue
        m = re.fullmatch(r"text\s*~\s*(.+)", c)
        if m:
            t = unquote(m.group(1)).strip('"')
            tests.append(lambda i, t=t: t in (i.get("description") or "") or t in i.get("summary", "")); continue
        m = re.fullmatch(r"\((.*)\)", c, re.S)
        if m:
            keys = load("intake.json", {}).get(m.group(1))
            if keys is None:
                raise ValueError(f"unknown clause {c}")
            tests.append(lambda i, keys=keys: i["key"] in keys); continue
        raise ValueError(f"unsupported JQL: {c}")
    return lambda i: all(t(i) for t in tests)


def status_obj(i):
    return {"name": i.get("status", "To Do"), "statusCategory": {"key": i.get("category", "new")}}


def comment_obj(c, props=False):
    o = {"id": str(c["id"]), "body": c.get("body", ""),
         "author": {"displayName": c.get("author", "factory"), "accountId": "acc-1"},
         "created": c.get("created", "2020-01-01T00:00:00.000+0000")}
    if props:   # like Jira: only with expand=properties
        o["properties"] = c.get("properties", [])
    return o


def fields(i, want):
    f = {"summary": i.get("summary", ""), "description": i.get("description"), "labels": i.get("labels", []),
         "status": status_obj(i), "created": i.get("created", "2020-01-01T00:00:00.000+0000"),
         "updated": i.get("updated", "2020-01-01T00:00:00.000+0000"),
         "resolution": {"name": i["resolution"]} if i.get("resolution") else None,
         "parent": {"key": i["parent"]} if i.get("parent") else None,
         "comment": {"comments": [comment_obj(c) for c in i.get("comments", [])], "startAt": 0,
                     "maxResults": 1048576, "total": len(i.get("comments", []))}}
    return {k: v for k, v in f.items() if not want or k in want}


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, obj=None):
        data = b"" if obj is None else json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _handle(self, method):
        IDLE[0] = 0
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n).decode() if n else ""
        with LOCK:
            with open(os.path.join(DATA, "requests.log"), "a") as f:
                f.write(f"{method} {self.path} {raw}\n")
            if not (self.headers.get("Authorization") or "").startswith("Basic "):
                return self._send(401, {"errorMessages": ["not authenticated"]})
            try:
                return self._route(method, urlparse(self.path), json.loads(raw) if raw else {})
            except (ValueError, KeyError, StopIteration) as e:
                return self._send(400, {"errorMessages": [str(e)]})

    def _route(self, method, url, body):
        issues = load("issues.json", [])
        q = parse_qs(url.query)
        p = url.path.rstrip("/")

        def find(key):
            return next(i for i in issues if i["key"] == key)

        if method == "POST" and p == "/rest/api/2/search/jql":
            hits = [i for i in issues if matcher(body["jql"])(i)]
            at, mx = int(body.get("nextPageToken") or 0), int(body.get("maxResults", 50))
            page, last = hits[at:at + mx], at + mx >= len(hits)
            out = {"issues": [{"key": i["key"], "fields": fields(i, body.get("fields"))} for i in page],
                   "isLast": last}
            if not last:
                out["nextPageToken"] = str(at + mx)
            return self._send(200, out)
        if method == "POST" and p == "/rest/api/2/issue":
            f = body["fields"]
            proj = f["project"]["key"]
            n = 1 + max([int(i["key"].rsplit("-", 1)[1]) for i in issues] or [0])
            issues.append({"key": f"{proj}-{n}", "summary": f["summary"], "description": f.get("description"),
                           "labels": f.get("labels", []), "issuetype": f["issuetype"]["name"], "comments": []})
            save(issues)
            return self._send(201, {"id": str(10000 + n), "key": f"{proj}-{n}"})
        m = re.fullmatch(r"/rest/api/2/issue/([A-Z][A-Z0-9]*-\d+)(/comment(?:/(\d+))?|/transitions)?", p)
        if not m:
            return self._send(404, {"errorMessages": [f"no route {method} {p}"]})
        try:
            i = find(m.group(1))
        except StopIteration:
            return self._send(404, {"errorMessages": ["Issue does not exist"]})
        sub = m.group(2) or ""
        if sub == "" and method == "GET":
            want = q.get("fields", [""])[0].split(",") if q.get("fields") else None
            return self._send(200, {"key": i["key"], "fields": fields(i, [w for w in want or [] if w])})
        if sub == "" and method == "PUT":
            for op in body.get("update", {}).get("labels", []):
                if "add" in op and op["add"] not in i.setdefault("labels", []):
                    i["labels"].append(op["add"])
                if "remove" in op:
                    i["labels"] = [x for x in i.get("labels", []) if x != op["remove"]]
            save(issues)
            return self._send(204)
        if sub == "/comment" and method == "GET":
            cs = i.get("comments", [])
            at, mx = int(q.get("startAt", ["0"])[0]), int(q.get("maxResults", ["50"])[0])
            return self._send(200, {"startAt": at, "maxResults": mx, "total": len(cs),
                                    "comments": [comment_obj(c, "properties" in q.get("expand", [""])[0])
                                                 for c in cs[at:at + mx]]})
        if sub == "/comment" and method == "POST":
            ids = [int(c["id"]) for x in issues for c in x.get("comments", [])]
            c = {"id": str(1 + max(ids or [10000])), "body": body["body"], "author": "factory",
                 "created": "2020-01-02T00:00:00.000+0000"}
            if body.get("properties"):
                c["properties"] = body["properties"]
            i.setdefault("comments", []).append(c)
            save(issues)
            return self._send(201, comment_obj(c))
        if sub.startswith("/comment/") and method == "DELETE":
            before = len(i.get("comments", []))
            i["comments"] = [c for c in i.get("comments", []) if str(c["id"]) != m.group(3)]
            if len(i["comments"]) == before:
                return self._send(404, {"errorMessages": ["no such comment"]})
            save(issues)
            return self._send(204)
        offered = [t for t in load("transitions.json", []) if t["to"] != i.get("status", "To Do")]
        if sub == "/transitions" and method == "GET":
            return self._send(200, {"transitions": [
                {"id": t["id"], "name": t["name"],
                 "to": {"name": t["to"], "statusCategory": {"key": t.get("category", "indeterminate")}}}
                for t in offered]})
        if sub == "/transitions" and method == "POST":
            t = next(t for t in offered if t["id"] == body["transition"]["id"])
            i["status"], i["category"] = t["to"], t.get("category", "indeterminate")
            save(issues)
            return self._send(204)
        return self._send(405, {"errorMessages": [f"{method} not allowed"]})

    def do_GET(self):
        self._handle("GET")

    def do_POST(self):
        self._handle("POST")

    def do_PUT(self):
        self._handle("PUT")

    def do_DELETE(self):
        self._handle("DELETE")


def watchdog(srv):
    import time
    while IDLE[0] < 300:
        time.sleep(1)
        IDLE[0] += 1
    srv.shutdown()


if __name__ == "__main__":
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    threading.Thread(target=watchdog, args=(srv,), daemon=True).start()
    open(os.path.join(DATA, "started"), "w").close()
    srv.serve_forever()
