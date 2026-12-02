"""GitHub Issues through `gh`. Labels are the factory's state (BR-15): it never reads Projects, issue
types or custom fields. A product may opt in to the factory *writing* a GitHub Projects field as a mirror
of the factory status, which the factory never reads back.

repos.yaml:
  tracker:
    type: github
    repo: owner/name
    intake: 'assignee:alice -label:epic'    # optional: search qualifiers for L1's queue only
    board: {project: owner/3, field: Status} # optional: the mirror's board; labels.md names the options
    close: {}                                # optional: {} = a person closes; or {done: completed,
                                             #   wontfix: not planned} (gh issue close --reason values)
"""
import json
import os
import re
import subprocess
import tempfile

from .base import Tracker, TrackerError

FIELDS = "number,title,labels,state,createdAt,updatedAt"


class GitHubTracker(Tracker):
    def __init__(self, ws):
        super().__init__(ws)
        self.repo = ws.tracker_cfg.get("repo")
        if not self.repo:
            raise TrackerError("tracker.repo is required for a github tracker")
        self._labels_seen = None
        self._board = None      # {"owner", "number", "id", "field", "options": {name: id}}
        self._items = {}        # ticket id -> project item id

    def _gh(self, *args, input=None):
        r = subprocess.run(["gh", *args], capture_output=True, text=True, input=input)
        if r.returncode != 0:
            raise TrackerError(f"gh {' '.join(args[:3])} failed: {r.stderr.strip()}")
        return r.stdout

    @staticmethod
    def _norm(i):
        return {"id": str(i["number"]), "title": i.get("title", ""),
                "labels": [lb["name"] for lb in i.get("labels") or []],
                "state": (i.get("state") or "OPEN").lower(),
                "created_at": i.get("createdAt"), "updated_at": i.get("updatedAt"),
                "body": i.get("body"), "url": i.get("url")}

    def _list_open(self, label=None, limit=500, search=None):
        args = ["issue", "list", "-R", self.repo, "--state", "open", "--limit", str(limit), "--json", FIELDS]
        if label:
            args += ["--label", label]
        if search:
            args += ["--search", search]
        return [self._norm(i) for i in json.loads(self._gh(*args) or "[]")]

    def _list_intake(self):
        return self._list_open(search=self.ws.workflow["intake"])

    # ---- status mirror: a single-select field on a GitHub Projects board
    def _board_info(self):
        if self._board is None:
            board = self.ws.workflow["board"] or {}
            if "/" not in str(board.get("project") or ""):
                raise TrackerError("tracker.board.project (<owner>/<number>) is not set")
            owner, number = str(board["project"]).rsplit("/", 1)
            name = board.get("field") or "Status"
            pid = json.loads(self._gh("project", "view", number, "--owner", owner, "--format", "json"))["id"]
            fields = json.loads(self._gh("project", "field-list", number, "--owner", owner, "--format", "json"))
            f = next((x for x in fields.get("fields") or [] if x.get("name") == name), None)
            if not f:
                raise TrackerError(f"board {owner}/{number} has no field '{name}'")
            self._board = {"owner": owner, "number": number, "id": pid, "field": f["id"], "name": name,
                           "options": {o["name"]: o["id"] for o in f.get("options") or []}}
        return self._board

    def _item(self, b, tid):
        if tid not in self._items:
            out = json.loads(self._gh("project", "item-list", b["number"], "--owner", b["owner"], "--limit",
                                      "1000", "--format", "json"))
            for it in out.get("items") or []:
                c = it.get("content") or {}
                if str(c.get("number")) == tid and str(c.get("repository") or self.repo).lower() == self.repo.lower():
                    self._items[tid] = it["id"]
                    break
            else:
                url = self._get(tid).get("url") or f"https://github.com/{self.repo}/issues/{tid}"
                self._items[tid] = json.loads(self._gh("project", "item-add", b["number"], "--owner", b["owner"],
                                                       "--url", url, "--format", "json"))["id"]
        return self._items[tid]

    def _mirror(self, tid, status):
        want = self.ws.tracker_status[status]
        b = self._board_info()
        if want not in b["options"]:
            raise TrackerError(f"board field '{b['name']}' has no option '{want}'")
        self._gh("project", "item-edit", "--id", self._item(b, str(tid)), "--project-id", b["id"],
                 "--field-id", b["field"], "--single-select-option-id", b["options"][want])

    def _list_closed(self, limit):
        out = self._gh("issue", "list", "-R", self.repo, "--state", "closed", "--limit", str(limit),
                       "--search", "sort:updated-desc", "--json", FIELDS + ",stateReason")
        return [dict(self._norm(i), close_reason=(i.get("stateReason") or "completed").lower())
                for i in json.loads(out or "[]")]

    def _search_body(self, text):
        out = self._gh("issue", "list", "-R", self.repo, "--state", "open", "--limit", "50",
                       "--search", f'"{text}" in:body', "--json", FIELDS)
        return [self._norm(i) for i in json.loads(out or "[]")]

    def _get(self, tid):
        i = json.loads(self._gh("issue", "view", str(tid), "-R", self.repo, "--json",
                                FIELDS + ",body,url,comments"))
        t = self._norm(i)
        t["comments"] = []
        for c in i.get("comments") or []:
            m = re.search(r"issuecomment-(\d+)", c.get("url") or "")
            t["comments"].append({"id": m.group(1) if m else c.get("id"), "body": c.get("body", ""),
                                  "author": (c.get("author") or {}).get("login", ""),
                                  "created_at": c.get("createdAt")})
        return t

    def _add_label(self, tid, label):
        self._gh("issue", "edit", str(tid), "-R", self.repo, "--add-label", label)

    def _remove_label(self, tid, label):
        self._gh("issue", "edit", str(tid), "-R", self.repo, "--remove-label", label)

    def _comment(self, tid, body):
        out = self._gh("api", "-X", "POST", f"repos/{self.repo}/issues/{tid}/comments", "--input", "-",
                       input=json.dumps({"body": body}))
        return str(json.loads(out)["id"])

    def _delete_comment(self, tid, cid):
        self._gh("api", "-X", "DELETE", f"repos/{self.repo}/issues/comments/{cid}")

    def _create(self, title, body, labels):
        with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False) as f:
            f.write(body)
        try:
            args = ["issue", "create", "-R", self.repo, "--title", title, "--body-file", f.name]
            for lb in labels:
                args += ["--label", lb]
            url = self._gh(*args).strip().splitlines()[-1]
        finally:
            os.unlink(f.name)
        return url.rstrip("/").rsplit("/", 1)[-1]

    def _close(self, tid, reason):
        why = (self.ws.workflow["close"] or {}).get(reason) or ("completed" if reason == "done" else "not planned")
        self._gh("issue", "close", str(tid), "-R", self.repo, "--reason", why)

    def _ensure_label(self, label):
        if self._labels_seen is None:
            out = self._gh("label", "list", "-R", self.repo, "--limit", "500", "--json", "name")
            self._labels_seen = {x["name"] for x in json.loads(out or "[]")}
        if label not in self._labels_seen:
            self._gh("label", "create", label, "-R", self.repo, "--force")
            self._labels_seen.add(label)
