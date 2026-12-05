"""Status handling and the two-phase claim protocol (C-app §4), shared by every tracker backend.

Callers use factory status names; the backend sees label strings from the workspace labels map.
A ticket with zero factory labels has status `none` (L1's queue); two or more means a label swap
is in progress (BR-5) and every reader skips it.

A product's own ticket flow is described by three workflow settings (`Workspace.workflow`), each
reproducing the default when unset: an intake filter on L1's queue (`_list_intake`), a one-way mirror of
the factory status to the tracker's own status (`_mirror`, never read back, BR-15), and whether the
factory closes `done`/`wontfix` tickets (`closes`).
"""
import hashlib
from datetime import datetime, timezone

from .. import markers, report

LOST = 3


def now_iso():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_ts(s):
    return datetime.strptime(s[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc)


def fingerprint_hash(text):
    return "fp-" + hashlib.sha256(text.encode()).hexdigest()[:16]


class TrackerError(Exception):
    pass


class Tracker:
    def __init__(self, ws):
        self.ws = ws
        self.mirror_log = []   # one sentence per tracker-status mirror that failed; the worker reports them

    @property
    def closes(self):
        """False when the product set `close: {}`: a person closes tickets, the factory only labels them."""
        return self.ws.workflow["close"] != {}

    def finished(self, ticket):
        """True when a ticket left the pipeline: closed, or labelled `done`/`wontfix` (under `close: {}` such a
        ticket stays open, yet is as finished as a closed one)."""
        if ticket.get("state", "open") != "open":
            return True
        st, moving = self.status(ticket)
        return not moving and st in ("done", "wontfix")

    def ref(self, tid):
        """How people write a ticket's id in text (`#12`; Jira overrides with its key)."""
        return "#" + str(tid)

    # ---- primitives (backends implement)
    def _list_open(self, label=None, limit=500):
        raise NotImplementedError

    def _list_closed(self, limit):
        raise NotImplementedError

    def _get(self, tid):
        raise NotImplementedError

    def _add_label(self, tid, label):
        raise NotImplementedError

    def _remove_label(self, tid, label):
        raise NotImplementedError

    def _comment(self, tid, body):
        raise NotImplementedError

    def _delete_comment(self, tid, cid):
        raise NotImplementedError

    def _create(self, title, body, labels):
        raise NotImplementedError

    def _close(self, tid, reason):
        raise NotImplementedError

    def _list_intake(self):
        """Open tickets that may enter L1 (the product's intake filter applies here only)."""
        return self._list_open()

    def _mirror(self, tid, status):
        """Set the tracker's own status for `status` (ws.tracker_status[status]). Backends that support a
        mirror override this; raising is fine, the caller logs it."""

    def _mirror_safe(self, tid, status):
        if status not in self.ws.tracker_status:
            return
        try:
            self._mirror(tid, status)
        except Exception as e:  # noqa: BLE001 - best effort: labels stay the truth
            self.mirror_log.append(f"Tracker status not mirrored for {self.ref(tid)} "
                                   f"(`{status}` → {self.ws.tracker_status[status]}): {e}")

    def _search_body(self, text):
        """Open tickets whose body contains `text` (may over-match; callers re-check)."""
        return [t for t in self._list_open() if text in (self._get(t["id"]).get("body") or "")]

    def _ensure_label(self, label):
        pass

    def _add(self, tid, label):
        self._ensure_label(label)
        self._add_label(tid, label)

    # ---- status
    def factory_statuses(self, ticket):
        return [self.ws.status_of_label[lb] for lb in ticket.get("labels", []) if lb in self.ws.status_of_label]

    def status(self, ticket):
        """(status, in_transition)."""
        st = self.factory_statuses(ticket)
        if not st:
            return "none", False
        if len(st) == 1:
            return st[0], False
        return None, True

    def size(self, ticket):
        for lb in ticket.get("labels", []):
            if lb in self.ws.size_of_label:
                return self.ws.size_of_label[lb]
        return None

    def list(self, status, limit=50):
        if status == "none":
            cands = self._list_intake()
        else:
            cands = self._list_open(label=self.ws.labels[status])
        out = []
        for t in cands:
            st, moving = self.status(t)
            if not moving and st == status:
                t["status"] = st
                out.append(t)
        out.sort(key=lambda t: (t.get("created_at") or "", _num(t["id"])))
        return out[:limit]

    def list_all(self):
        """Open tickets carrying any factory label, plus their status (None while in transition)."""
        out = []
        for t in self._list_open():
            st, moving = self.status(t)
            if st != "none" or moving:
                t["status"] = st
                t["in_transition"] = moving
                out.append(t)
        return out

    def list_closed(self, limit=50):
        """Recently updated closed tickets, with `close_reason` (completed, not_planned, duplicate, done, wontfix)."""
        return self._list_closed(limit)

    def get(self, tid):
        t = self._get(str(tid))
        st, moving = self.status(t)
        t["status"], t["in_transition"] = st, moving
        return t

    def _swap(self, tid, to, current):
        """Add before remove, so a crash leaves two labels (visible), never none."""
        if to != "none" and self.ws.labels[to] not in current:
            self._add(tid, self.ws.labels[to])
        for lb in current:
            if lb in self.ws.status_of_label and (to == "none" or lb != self.ws.labels[to]):
                self._remove_label(tid, lb)
        self._mirror_safe(tid, to)

    def set_status(self, tid, to):
        t = self._get(str(tid))
        self._swap(str(tid), to, t.get("labels", []))

    def add_labels(self, tid, labels):
        t = self._get(str(tid))
        for lb in labels:
            if lb not in t.get("labels", []):
                self._add(str(tid), lb)

    def comment(self, tid, body):
        return self._comment(str(tid), body)

    # ---- claim protocol
    @staticmethod
    def _boundary(comments):
        """Index of the comment holding the latest report or release marker (-1 if none)."""
        idx = -1
        for i, c in enumerate(comments):
            if any(m.kind in ("report", "release") for m in markers.parse(c.get("body", ""))):
                idx = i
        return idx

    def claim(self, tid, frm, to, step, run):
        """Two-phase claim. Returns True when this run won it."""
        tid = str(tid)
        t = self.get(tid)
        if t.get("state", "open") != "open" or t["in_transition"] or t["status"] != frm:
            return False
        cid = self._comment(tid, report.claim_text(step, run) + markers.fmt("claim", step=step, run=run, at=now_iso()))
        cur = self._get(tid).get("labels", [])
        if self.ws.labels[to] not in cur:
            self._add(tid, self.ws.labels[to])
        if frm != "none" and self.ws.labels[frm] in cur:
            self._remove_label(tid, self.ws.labels[frm])
        t = self._get(tid)
        comments = t.get("comments", [])
        after = comments[self._boundary(comments) + 1:]
        claims = [m for m in markers.in_comments(after, "claim") if m.get("step") == step]
        won = self.ws.labels[to] in t.get("labels", []) and bool(claims) and claims[0].get("run") == run
        if not won:
            try:
                self._delete_comment(tid, cid)
            except Exception:
                pass
        else:
            self._mirror_safe(tid, to)
        return won

    def release(self, tid, to, step, run, reason, attempt=None, limit=None, **facts):
        """Undo a claim. `facts` (model_name, cost_usd) are recorded so a failed run still counts."""
        tid = str(tid)
        self._comment(tid, report.release_text(step, run, reason, attempt, limit)
                      + markers.fmt("release", step=step, run=run, to=to, reason=reason, attempt=attempt,
                                    at=now_iso(), **facts))
        self.drop_claims(tid, run)
        self.set_status(tid, to)

    def drop_claims(self, tid, run):
        """Delete the claim comments of a run that has ended (its report or release is posted, so the
        claim protocol no longer reads them). Best effort: a claim left behind is only noise."""
        try:
            for c in self._get(str(tid)).get("comments", []):
                ms = markers.parse(c.get("body", ""))
                if ms and all(m.kind == "claim" and m.get("run") == run for m in ms):
                    self._delete_comment(str(tid), c["id"])
        except Exception:  # noqa: BLE001
            pass

    # ---- tickets
    def find(self, fingerprint):
        fp = fingerprint if fingerprint.startswith("fp-") else fingerprint_hash(fingerprint)
        hits = []
        for t in self._search_body(fp):
            full = self._get(t["id"])
            if self.finished(full):
                continue
            if any(m.get("value") == fp for m in markers.parse(full.get("body", "")) if m.kind == "fingerprint"):
                hits.append(full)
        return hits

    def create(self, title, body, status="none", fingerprint=None, origin=None, step=None, generation=None,
               extra_labels=()):
        """Create a ticket. Returns (id, created). Refuses (returns the existing id, False) when an
        open ticket has the same fingerprint (BR-11)."""
        fp = None
        if fingerprint:
            fp = fingerprint if fingerprint.startswith("fp-") else fingerprint_hash(fingerprint)
            dup = self.find(fp)
            if dup:
                return dup[0]["id"], False
        body = (body or "").rstrip() + "\n"
        if origin:
            body += "\n" + markers.fmt("origin", ticket=origin, step=step, generation=generation)
        if fp:
            body += "\n" + markers.fmt("fingerprint", value=fp)
        labels = list(extra_labels)
        if status != "none":
            labels.append(self.ws.labels[status])
        for lb in labels:
            self._ensure_label(lb)
        return str(self._create(title, body, labels)), True

    def close(self, tid, status):
        if status not in ("done", "wontfix"):
            raise TrackerError("close is only for done and wontfix")
        self.set_status(tid, status)
        if self.closes:
            self._close(str(tid), status)

    def ensure_labels(self):
        made = []
        for lb in self.ws.labels.values():
            self._ensure_label(lb)
            made.append(lb)
        return made


def _num(tid):
    """The number in a ticket id: `12` → 12, `EX-123` → 123, else 0 (for sorting)."""
    try:
        return int(str(tid).rsplit("-", 1)[-1])
    except ValueError:
        return 0
