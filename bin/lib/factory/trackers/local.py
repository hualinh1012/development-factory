"""Local tracker: one JSON file per ticket in a folder. For offline products, demos and tests.

repos.yaml:
  tracker: {type: local, path: tickets}      # folder, relative to the workspace (or absolute)
"""
import fcntl
import json
import os
from contextlib import contextmanager

from .base import Tracker, TrackerError, now_iso


class LocalTracker(Tracker):
    def __init__(self, ws):
        super().__init__(ws)
        p = ws.tracker_cfg.get("path") or "tickets"
        self.dir = p if os.path.isabs(p) else os.path.join(ws.path, p)
        os.makedirs(self.dir, exist_ok=True)

    @property
    def closes(self):
        """The local tracker always closes `done`/`wontfix` tickets; it has no intake filter or mirror."""
        return True

    @contextmanager
    def _lock(self):
        with open(os.path.join(self.dir, ".lock"), "a+") as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(f, fcntl.LOCK_UN)

    def _path(self, tid):
        if not str(tid).isdigit():
            raise TrackerError(f"bad ticket id {tid}")
        return os.path.join(self.dir, f"{tid}.json")

    def _load(self, tid):
        p = self._path(tid)
        if not os.path.isfile(p):
            raise TrackerError(f"no ticket {tid}")
        with open(p) as f:
            return json.load(f)

    def _save(self, t):
        t["updated_at"] = now_iso()
        tmp = self._path(t["id"]) + ".tmp"
        with open(tmp, "w") as f:
            json.dump(t, f, indent=1)
        os.replace(tmp, self._path(t["id"]))

    def _all(self):
        out = []
        for n in os.listdir(self.dir):
            if n.endswith(".json"):
                with open(os.path.join(self.dir, n)) as f:
                    out.append(json.load(f))
        return out

    def _summary(self, t):
        return {k: t.get(k) for k in ("id", "title", "labels", "state", "created_at", "updated_at")}

    def _list_open(self, label=None, limit=500):
        res = [self._summary(t) for t in self._all()
               if t.get("state") == "open" and (label is None or label in t.get("labels", []))]
        return res[:limit]

    def _list_closed(self, limit):
        ts = sorted((t for t in self._all() if t.get("state") == "closed"), key=lambda t: t["updated_at"], reverse=True)
        return [dict(self._summary(t), close_reason=t.get("close_reason")) for t in ts[:limit]]

    def _get(self, tid):
        return self._load(tid)

    def _mutate(self, tid, fn):
        with self._lock():
            t = self._load(tid)
            r = fn(t)
            self._save(t)
            return r

    def _add_label(self, tid, label):
        self._mutate(tid, lambda t: label in t["labels"] or t["labels"].append(label))

    def _remove_label(self, tid, label):
        self._mutate(tid, lambda t: t.__setitem__("labels", [x for x in t["labels"] if x != label]))

    def _comment(self, tid, body):
        def add(t):
            cid = str(t.get("next_comment", 1))
            t["next_comment"] = int(cid) + 1
            t["comments"].append({"id": cid, "body": body, "author": os.environ.get("FACTORY_ACTOR", "factory"),
                                  "created_at": now_iso()})
            return cid
        return self._mutate(tid, add)

    def _delete_comment(self, tid, cid):
        self._mutate(tid, lambda t: t.__setitem__("comments", [c for c in t["comments"] if c["id"] != str(cid)]))

    def _create(self, title, body, labels):
        with self._lock():
            ids = [int(n[:-5]) for n in os.listdir(self.dir) if n.endswith(".json") and n[:-5].isdigit()]
            tid = str(max(ids, default=0) + 1)
            ts = now_iso()
            self._save({"id": tid, "title": title, "body": body, "labels": list(labels), "state": "open",
                        "comments": [], "created_at": ts, "updated_at": ts})
            return tid

    def _close(self, tid, reason):
        self._mutate(tid, lambda t: t.update(state="closed", close_reason=reason))
