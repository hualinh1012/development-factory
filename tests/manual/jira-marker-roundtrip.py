#!/usr/bin/env python3
"""Spike: do signed factory markers survive a Jira Cloud comment?

Posts one comment holding a report marker and a claim marker (REST v2), reads it back, prints
ROUNDTRIP OK when the body is byte-identical and every marker is trusted(), else prints a diff.
Then deletes the comment. With --wrap each marker is sent inside {noformat}...{noformat} and
unwrapped on read. With --dry-run no HTTP is made: an in-memory echo stands in for Jira.

Touches a real ticket unless --dry-run: the owner runs it, or says yes first.
  FACTORY_JIRA_EMAIL=... FACTORY_JIRA_API_TOKEN=... FACTORY_SIGNING_KEY=spike \
    python3 -I tests/manual/jira-marker-roundtrip.py --site https://<site> --issue <KEY> [--wrap]
"""
import argparse
import base64
import difflib
import json
import os
import re
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "..", "bin", "lib"))
from factory import markers, report  # noqa: E402

MARKER = re.compile(r"<!--\s*factory:.*?-->", re.S)
WRAPPED = re.compile(r"\{noformat\}\n(<!--\s*factory:.*?-->)\n\{noformat\}", re.S)


def wrap(body):
    return MARKER.sub(lambda m: "{noformat}\n" + m.group(0) + "\n{noformat}", body)


def unwrap(body):
    return WRAPPED.sub(lambda m: m.group(1), body)


class Echo:
    """In-memory stand-in for Jira: stores and returns the body unchanged."""
    def __init__(self):
        self.comments = {}

    def post(self, body):
        cid = str(len(self.comments) + 1)
        self.comments[cid] = body
        return cid

    def get(self, cid):
        return self.comments[cid]

    def delete(self, cid):
        del self.comments[cid]


class Jira:
    def __init__(self, site, issue, email, token):
        self.url = f"{site.rstrip('/')}/rest/api/2/issue/{issue}/comment"
        self.auth = "Basic " + base64.b64encode(f"{email}:{token}".encode()).decode()

    def _call(self, method, url, data=None):
        req = urllib.request.Request(url, method=method, headers={
            "Authorization": self.auth, "Accept": "application/json", "Content-Type": "application/json"},
            data=json.dumps(data).encode() if data is not None else None)
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                raw = r.read()
        except urllib.error.HTTPError as e:
            sys.exit(f"{method} {url} failed: HTTP {e.code} {e.read()[:300].decode('utf-8', 'replace')}")
        return json.loads(raw) if raw else None

    def post(self, body):
        return self._call("POST", self.url, {"body": body})["id"]

    def get(self, cid):
        return self._call("GET", f"{self.url}/{cid}")["body"]

    def delete(self, cid):
        self._call("DELETE", f"{self.url}/{cid}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--site", help="Jira Cloud site, e.g. https://example.atlassian.net")
    ap.add_argument("--issue", help="test issue key, e.g. TEST-1")
    ap.add_argument("--wrap", action="store_true", help="send each marker inside {noformat}, unwrap on read")
    ap.add_argument("--dry-run", action="store_true", help="no HTTP: round-trip through an in-memory echo")
    a = ap.parse_args()

    if not os.environ.get("FACTORY_SIGNING_KEY"):
        sys.exit("FACTORY_SIGNING_KEY must be set (use FACTORY_SIGNING_KEY=spike)")
    if a.dry_run:
        jira = Echo()
    else:
        email, token = os.environ.get("FACTORY_JIRA_EMAIL"), os.environ.get("FACTORY_JIRA_API_TOKEN")
        if not (a.site and a.issue and email and token):
            print("need --site, --issue and env FACTORY_JIRA_EMAIL, FACTORY_JIRA_API_TOKEN", file=sys.stderr)
            return 2
        jira = Jira(a.site, a.issue, email, token)

    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    text, _ = report.build("L2", "spike", "local", "handed-on", "factory:ready", "factory:in-progress",
                           "Marker round-trip spike (safe to delete).")
    body = text + markers.fmt("claim", step="L2", run="spike", at=now) + "\n"
    sent = wrap(body) if a.wrap else body

    cid = jira.post(sent)
    try:
        got = jira.get(cid)
    finally:
        jira.delete(cid)
    if a.wrap:
        got = unwrap(got)

    found = markers.parse(got)
    ok = got == body and len(found) == 2 and all(m.trusted() for m in found)
    if ok:
        print("ROUNDTRIP OK" + (" (wrapped)" if a.wrap else ""))
        return 0
    print("ROUNDTRIP FAILED" + (" (wrapped)" if a.wrap else ""))
    print(f"markers found: {len(found)}; trusted: {sum(m.trusted() for m in found)}")
    print("".join(difflib.unified_diff(body.splitlines(True), got.splitlines(True), "sent", "read")))
    return 1


if __name__ == "__main__":
    sys.exit(main())
