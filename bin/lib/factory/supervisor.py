"""The supervisor (C-app §2): a deterministic script, never an agent. For one product it
- releases stale claims (BR-3) and counts them as failed attempts,
- repairs tickets left in transition (zero-or-two labels, BR-5),
- returns `blocked` tickets to `ready-for-agent` when their blockers have closed,
- returns `needs-info` tickets to `triage` when someone answers after L2's question,
- sets `merged` when a person merged an `awaiting-merge` PR, and sends the ticket back when that PR
  went stale (conflicts, failed checks, new commits since the verdict, closed),
- gives a ticket a person closed its final status, and sends a reopened `done` one back to triage,
- enforces the review-loop cap on tickets waiting in `changes-requested`,
and reports every action on the ticket and to the dashboard."""
import sys
import time
from datetime import datetime, timezone

from . import config, githost, markers, report, worker
from .trackers import load as load_tracker
from .trackers.base import now_iso, parse_ts


def _age_min(ts):
    try:
        return (datetime.now(timezone.utc) - parse_ts(ts)).total_seconds() / 60
    except (TypeError, ValueError):
        return 0


class Supervisor:
    def __init__(self, product, mode="local", tracker=None):
        self.product = product
        self.ws = config.Workspace.for_product(product)
        self.tracker = tracker or load_tracker(self.ws)
        self.mode = mode
        self.run = worker.new_run_id()
        self.grace = config.steps_config()["supervisor"].get("transition_grace_min", 5)
        self.actions = []

    def _worker(self, step, run=None):
        return worker.Worker(step, self.product, mode=self.mode, run=run or self.run, tracker=self.tracker)

    def _act(self, ticket, before, after, summary, links=None):
        # mirror failures logged before this action belong to another ticket: drain them, so only this
        # action's own failures join its summary
        stale = list(getattr(self.tracker, "mirror_log", None) or [])
        if stale:
            del self.tracker.mirror_log[:]
            for line in stale:
                print(f"supervisor: {line}", file=sys.stderr)
        text, data = report.build("supervisor", self.run, self.mode, "handed-on", before, after, summary, links=links)
        self.tracker.comment(ticket["id"], text)
        if after in ("done", "wontfix") and ticket.get("state", "open") == "open":
            self.tracker.close(ticket["id"], after)
        else:
            self.tracker.set_status(ticket["id"], after)
        summary = worker.with_mirror_log(self.tracker, summary)   # mirror failures go to the dashboard
        report.notify(self.product, ticket["id"], ticket.get("title", ""), data, summary)
        self.actions.append({"ticket": ticket["id"], "from": before, "to": after, "why": summary})

    def run_once(self):
        started = time.time()
        self.stale_claims()
        self.transitions()
        self.blocked()
        self.answered()
        self.awaiting_merge()
        self.closed_by_people()
        self.review_cap()
        report.runlog({"ts": now_iso(), "run": self.run,
                       "mode": self.mode, "product": self.product, "step": "supervisor",
                       "duration_s": int(time.time() - started), "outcome": "handed-on" if self.actions
                       else "nothing-to-do", "actions": len(self.actions)})
        return {"run": self.run, "product": self.product, "actions": self.actions}

    def stale_claims(self):
        for wk, (step, _inp) in config.working_statuses().items():
            limit = config.step_def(step)["timeout_min"] + self.grace
            for t in self.tracker.list(wk, limit=200):
                full = self.tracker.get(t["id"])
                claims = [m for m in markers.in_comments(full.get("comments", []), "claim") if m.get("step") == step]
                age = _age_min(claims[-1].get("at")) if claims else _age_min(full.get("updated_at"))
                if age <= limit:
                    continue
                run = claims[-1].get("run") if claims else self.run
                r = self._worker(step, run).fail(full, f"stale claim: no result after {int(age)} min "
                                                       f"(limit {limit}); released by the supervisor")
                self.actions.append({"ticket": t["id"], "from": wk, "to": r.get("label"), "why": "stale claim"})

    def transitions(self):
        for t in self.tracker.list_all():
            if not t.get("in_transition") or _age_min(t.get("updated_at")) <= self.grace:
                continue
            full = self.tracker.get(t["id"])
            present = self.tracker.factory_statuses(full)
            want = None
            for m in reversed(markers.in_comments(full.get("comments", []))):
                if m.kind == "report" and m.trusted() and m.get("label_after"):
                    want = m["label_after"]
                elif m.kind == "release" and m.trusted() and m.get("to"):
                    want = m["to"]
                elif m.kind == "claim" and m.get("step") in config.steps_config()["steps"]:
                    sd = config.step_def(m["step"])
                    hits = [w for w in sd["working"] if w in present]
                    want = hits[0] if hits else None
                if want:
                    break
            if not want or want not in present:
                want = "needs-human"
            self._act(full, "/".join(present), want,
                      f"Repaired labels left in transition ({', '.join(present)}); kept `{want}` "
                      f"from the latest factory marker.")

    def blocked(self):
        w = self._worker("L3")
        for t in self.tracker.list("blocked", limit=200):
            full = self.tracker.get(t["id"])
            recs = [r for r in w.reports(full, "L3") if r.get("blocked_by")]
            if not recs:
                continue
            blockers = recs[-1]["blocked_by"]
            open_ = []
            for b in blockers:
                try:
                    if not self.tracker.finished(self.tracker.get(str(b).lstrip("#"))):
                        open_.append(b)
                except Exception:  # noqa: BLE001 - an unreadable blocker keeps the ticket blocked
                    open_.append(b)
            if not open_:
                self._act(full, "blocked", "ready-for-agent",
                          f"Blockers closed ({', '.join(self.tracker.ref(str(b).lstrip('#')) for b in blockers)}).")

    def answered(self):
        """`needs-info` → `triage` once someone comments after L2's question (B §3)."""
        for t in self.tracker.list("needs-info", limit=200):
            full = self.tracker.get(t["id"])
            comments = full.get("comments", [])
            last = max((i for i, c in enumerate(comments)
                        if any(m.kind == "report" for m in markers.parse(c.get("body", "")))), default=-1)
            replies = [c for c in comments[last + 1:] if not markers.parse(c.get("body", ""))]
            if last >= 0 and replies:
                who = replies[-1].get("author") or "someone"
                self._act(full, "needs-info", "triage", f"{who} answered; back to triage.")

    def awaiting_merge(self):
        w = self._worker("L8")
        for t in self.tracker.list("awaiting-merge", limit=200):
            full = self.tracker.get(t["id"])
            try:
                r, _ = w.prs_route(w.prs_of(full))
            except githost.GitHostError:
                continue
            if r:
                why = f"A person merged {r['links']['pr']}." if r["label"] == "merged" else r["summary"]
                self._act(full, "awaiting-merge", r["label"], why, links=r["links"])

    def closed_by_people(self):
        """A ticket a person closed leaves the pipeline: `done` or `wontfix`, by how it was closed. A `done` one
        they reopened goes back to triage, unless a person closes the product's tickets (`close: {}`): then an
        open `done` ticket is the normal case. A `wontfix` ticket stays parked, open or closed: only a person
        brings it back, by setting `triage`."""
        for t in self.tracker.list_closed():
            want = "wontfix" if t.get("close_reason") in ("not_planned", "duplicate", "wontfix") else "done"
            present = self.tracker.factory_statuses(t)
            if not present or present in (["done"], ["wontfix"]):
                continue
            self._act(t, "/".join(present), want, f"A person closed this ticket; it leaves the pipeline as `{want}`.")
        for t in self.tracker.list_all() if self.tracker.closes else []:
            if t.get("status") == "done" and _age_min(t.get("updated_at")) > self.grace:
                self._act(t, t["status"], "triage", "The ticket was reopened; back to triage.")

    def review_cap(self):
        cap = self.ws.policy.limits["review_cycles"]
        w = self._worker("L6")
        for t in self.tracker.list("changes-requested", limit=200):
            full = self.tracker.get(t["id"])
            cycles = sum(1 for r in w.reports(full, "L6") if r.get("label_after") == "in-review")
            if cycles >= cap:
                self._act(full, "changes-requested", "needs-human", f"Review loop cap reached ({cycles} fix cycles).")
