#!/usr/bin/env python3
"""Spike: can a Jira Cloud comment carry the factory's signed markers in a hidden comment property,
with a clean wiki-markup body for people?

Posts one comment (REST v2) whose body is wiki markup and whose `factory` property holds the marker
strings, reads it back through the comment list with `expand=properties,renderedBody` (the way the
tracker would), and prints PROPERTY ROUNDTRIP OK when the body is unchanged, the property holds the
same markers and every marker is trusted(). Also prints the rendered HTML so the body can be checked
for stray markup. Then deletes the comment, unless --keep.

Touches a real ticket: the owner runs it, or says yes first.
  FACTORY_JIRA_EMAIL=... FACTORY_JIRA_API_TOKEN=... FACTORY_SIGNING_KEY=spike \
    python3 -I tests/manual/jira-property-roundtrip.py --site https://<site> --issue <KEY> [--keep]
"""
import argparse
import base64
import json
import os
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "..", "bin", "lib"))
from factory import markers  # noqa: E402

PROP = "factory"

BODY = """\U0001F64B *L2 Triage* · needs a person
*Status:* {{triage}} → {{ready-for-human}} · *Next:* a developer picks this up
*Repo:* hub · *Size:* M · *Run:* {{spike}} (sonnet · 55 s · $0.38)

h4. Summary
Property round-trip spike (safe to delete). Bookkeeping lives in a hidden comment property.

h4. Action needed
* Take the brief below and open a draft MR against {{main}}.
* Move the ticket to {{in-review}}."""


def call(site, auth, method, path, data=None):
    req = urllib.request.Request(f"{site.rstrip('/')}/rest/api/2/{path}", method=method, headers={
        "Authorization": auth, "Accept": "application/json", "Content-Type": "application/json"},
        data=json.dumps(data).encode() if data is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read()
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path} failed: HTTP {e.code} {e.read()[:400].decode('utf-8', 'replace')}")
    return json.loads(raw) if raw.strip() else None


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--site", required=True)
    ap.add_argument("--issue", required=True)
    ap.add_argument("--keep", action="store_true", help="leave the comment, to look at it in Jira")
    a = ap.parse_args()
    if not os.environ.get("FACTORY_SIGNING_KEY"):
        sys.exit("FACTORY_SIGNING_KEY must be set (use FACTORY_SIGNING_KEY=spike)")
    email, token = os.environ.get("FACTORY_JIRA_EMAIL"), os.environ.get("FACTORY_JIRA_API_TOKEN")
    if not (email and token):
        sys.exit("set FACTORY_JIRA_EMAIL and FACTORY_JIRA_API_TOKEN")
    auth = "Basic " + base64.b64encode(f"{email}:{token}".encode()).decode()

    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    sent = [markers.fmt_json("report", {"v": 1, "run": "spike", "step": "L2", "outcome": "handed-on",
                                        "note": "a > b, \"quotes\" and ünïcode survive"}),
            markers.fmt("claim", step="L2", run="spike", at=now)]
    cid = call(a.site, auth, "POST", f"issue/{a.issue}/comment",
               {"body": BODY, "properties": [{"key": PROP, "value": {"v": 1, "markers": sent}}]})["id"]
    try:
        page = call(a.site, auth, "GET", f"issue/{a.issue}/comment?expand=properties,renderedBody&orderBy=-created&maxResults=5")
        c = next((c for c in page.get("comments") or [] if str(c["id"]) == str(cid)), None)
        if c is None:
            sys.exit("posted comment not found in the comment list")
        props = {p.get("key"): p.get("value") for p in c.get("properties") or []}
        got = (props.get(PROP) or {}).get("markers") or []
        found = markers.parse("\n".join(got))
        print("rendered body:\n" + (c.get("renderedBody") or "(none)") + "\n")
        checks = {"body unchanged": c.get("body") == BODY,
                  "property present": PROP in props,
                  "markers identical": got == sent,
                  "all trusted": len(found) == 2 and all(m.trusted() for m in found)}
        for k, v in checks.items():
            print(f"  {'ok  ' if v else 'FAIL'} {k}")
        if c.get("body") != BODY:
            print("body read back:\n" + repr(c.get("body")))
        ok = all(checks.values())
        print("PROPERTY ROUNDTRIP OK" if ok else "PROPERTY ROUNDTRIP FAILED")
        return 0 if ok else 1
    finally:
        if a.keep:
            print(f"kept comment {cid}")
        else:
            call(a.site, auth, "DELETE", f"issue/{a.issue}/comment/{cid}")
            print(f"deleted comment {cid}")


if __name__ == "__main__":
    sys.exit(main())
