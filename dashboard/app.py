"""Factory dashboard (C-app §7): one small monolithic app for every product, with no database.

It rebuilds its view from the trackers (labels and factory comments) on start and every few
minutes, and step workers keep it live by POSTing their reports. It never changes tickets and
never starts runs. Python 3.9+, stdlib only.
"""
import base64
import hmac
import html
import json
import os
import statistics
import sys
import threading
import time
from collections import deque
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "bin", "lib"))
from factory import config, markers  # noqa: E402
from factory.trackers import load as load_tracker  # noqa: E402
from factory.trackers.base import parse_ts  # noqa: E402

WAITING_ON_PERSON = ["needs-info", "needs-human", "ready-for-human", "awaiting-merge", "awaiting-deploy",
                     "test-failed", "deploy-failed"]


def _now():
    return datetime.now(timezone.utc)


def _age_h(ts):
    try:
        return round((_now() - parse_ts(ts)).total_seconds() / 3600, 1)
    except (TypeError, ValueError):
        return None


class View:
    """The in-memory view. Everything here can be rebuilt from the trackers."""

    def __init__(self, products=None):
        self.lock = threading.Lock()
        self.products = {}          # product -> {"tickets": {id: ticket}, "synced_at": ts, "error": str}
        self.runs = deque(maxlen=1000)
        self.run_ids = set()
        self.only = products
        self.tracked = {}
        self.trackers = {}          # product -> its tracker, for how people write a ticket's id (`ref`)

    # ---------------------------------------------------------- sync
    def product_names(self):
        if self.only:
            return list(self.only)
        return config.product_names()

    def sync(self, full=False):
        for p in self.product_names():
            try:
                ws = config.Workspace.for_product(p)
                if not ws.tracker_cfg.get("type"):
                    continue
                tr = load_tracker(ws)
                self.trackers[p] = tr
                open_ = tr.list_all()
                with self.lock:
                    cur = self.products.setdefault(p, {"tickets": {}, "synced_at": None, "error": None})
                    known = dict(cur["tickets"])
                fresh = {}
                for t in open_:
                    old = known.get(t["id"])
                    if not full and old and old.get("updated_at") == t.get("updated_at"):
                        fresh[t["id"]] = old
                        continue
                    fresh[t["id"]] = self._ticket(p, tr, tr.get(t["id"]))
                with self.lock:
                    # keep tickets that closed since the last pass, marked final
                    for tid, old in cur["tickets"].items():
                        if tid not in fresh and old.get("status") not in ("done", "wontfix"):
                            old = dict(old, status=old.get("last_label") or "done", closed=True)
                            fresh[tid] = old
                        elif tid not in fresh:
                            fresh[tid] = old
                    cur["tickets"], cur["synced_at"], cur["error"] = fresh, _now().isoformat(), None
            except Exception as e:  # noqa: BLE001 - one product's tracker failing must not stop the others
                with self.lock:
                    self.products.setdefault(p, {"tickets": {}, "synced_at": None})["error"] = str(e)

    def _ticket(self, product, tr, full):
        reports, claim = [], None
        for c in full.get("comments", []):
            for m in markers.parse(c.get("body", "")):
                if m.kind == "report":
                    d = dict(m, trusted=m.trusted())
                    d["summary"] = _summary_from_comment(c.get("body", ""))
                    reports.append(d)
                    self._add_run(product, full, d)
                    claim = None
                elif m.kind == "release":
                    # a failed run leaves a release, not a report: it still counts as a run (BR-16)
                    self._add_run(product, full, {
                        "run": m.get("run"), "step": m.get("step"), "outcome": m.get("outcome") or "failed",
                        "label_after": m.get("to"), "summary": m.get("reason", ""), "ts": m.get("at") or c.get("created_at"),
                        "model_name": m.get("model_name"),
                        "usage": {"cost_usd": float(m["cost_usd"])} if _num(m.get("cost_usd")) else {},
                        "trusted": m.trusted()})
                    claim = None
                elif m.kind == "claim":
                    claim = dict(m)
        return {"id": full["id"], "title": full.get("title", ""), "status": full.get("status"),
                "in_transition": full.get("in_transition", False), "updated_at": full.get("updated_at"),
                "created_at": full.get("created_at"), "size": tr.size(full), "reports": reports, "claim": claim,
                "last_label": reports[-1].get("label_after") if reports else None}

    def _add_run(self, product, ticket, d):
        rid = d.get("run")
        if not rid or (rid, d.get("step")) in self.run_ids:
            return
        self.run_ids.add((rid, d.get("step")))
        self.runs.append(dict(d, product=product, ticket=str(ticket.get("id", ticket.get("ticket"))),
                              ticket_title=ticket.get("title", ticket.get("ticket_title", ""))))

    # ---------------------------------------------------------- live reports
    def add_report(self, d):
        p, tid = d["product"], str(d["ticket"])
        with self.lock:
            cur = self.products.setdefault(p, {"tickets": {}, "synced_at": None, "error": None})
            t = cur["tickets"].setdefault(tid, {"id": tid, "title": d.get("ticket_title", ""), "reports": [],
                                                "status": None, "claim": None, "size": None})
            if d.get("ticket_title"):
                t["title"] = d["ticket_title"]
            if not any(r.get("run") == d.get("run") and r.get("step") == d.get("step") for r in t["reports"]):
                if d.get("label_before") is not None or d.get("outcome") in ("handed-on", "to-human"):
                    t["reports"].append(dict(d, trusted=None))
            if d.get("label_after"):
                t["status"] = d["label_after"]
                t["last_label"] = d["label_after"]
            t["claim"] = None
            t["updated_at"] = d.get("ts")
            self._add_run(p, {"id": tid, "title": t["title"]}, d)

    # ---------------------------------------------------------- queries
    def pipeline(self, p):
        cfg = config.steps_config()
        with self.lock:
            tickets = list((self.products.get(p) or {}).get("tickets", {}).values())
        cols = []
        for sid in cfg["order"]:
            s = cfg["steps"][sid]
            col = {"step": sid, "name": s["name"], "queued": [], "in_progress": [], "output": []}
            for t in tickets:
                light = {"id": t["id"], "title": t["title"], "status": t["status"], "age_h": _age_h(t.get("updated_at"))}
                if t["status"] in s["input"] or (sid == "L1" and t["status"] == "none"):
                    col["queued"].append(light)
                elif t["status"] in s["working"]:
                    c = t.get("claim") or {}
                    col["in_progress"].append(dict(light, run=c.get("run"), claimed_h=_age_h(c.get("at"))))
                elif t["status"] in s["outputs"] and t["status"] not in s["input"]:
                    col["output"].append(light)
            cols.append(col)
        return {"product": p, "columns": cols,
                "in_transition": [t["id"] for t in tickets if t.get("in_transition")],
                "synced_at": (self.products.get(p) or {}).get("synced_at"),
                "error": (self.products.get(p) or {}).get("error")}

    def ref(self, p, tid):
        """How the product's tracker writes a ticket id (`#12`, or a Jira key `EX-12` as is)."""
        tr = self.trackers.get(p)
        if tr is not None:
            return tr.ref(tid)
        return "#" + str(tid) if str(tid).isdigit() else str(tid)

    def ticket(self, p, tid):
        with self.lock:
            t = (self.products.get(p) or {}).get("tickets", {}).get(str(tid))
            return json.loads(json.dumps(t)) if t else None

    def needs_person(self):
        out = []
        with self.lock:
            for p, cur in self.products.items():
                for t in cur["tickets"].values():
                    if t.get("status") in WAITING_ON_PERSON:
                        out.append({"product": p, "id": t["id"], "title": t["title"], "status": t["status"],
                                    "updated_at": t.get("updated_at"), "age_h": _age_h(t.get("updated_at"))})
        return sorted(out, key=lambda x: x.get("updated_at") or "")

    def portfolio(self):
        today = _now().strftime("%Y-%m-%d")
        res = []
        with self.lock:
            items = list(self.products.items())
            runs = list(self.runs)
        for p, cur in items:
            by = {}
            for t in cur["tickets"].values():
                by[t.get("status") or "in-transition"] = by.get(t.get("status") or "in-transition", 0) + 1
            pr = [r for r in runs if r.get("product") == p]
            res.append({"product": p, "by_status": by,
                        "waiting_on_person": sum(by.get(s, 0) for s in WAITING_ON_PERSON),
                        "failures_today": sum(1 for r in pr if (r.get("ts") or "").startswith(today)
                                              and r.get("outcome") in ("failed", "timeout")),
                        "throughput_today": sum(1 for r in pr if (r.get("ts") or "").startswith(today)
                                                and r.get("label_after") == "done"),
                        "synced_at": cur.get("synced_at"), "error": cur.get("error")})
        return res

    def recent_runs(self, limit=200):
        with self.lock:
            return list(self.runs)[-limit:][::-1]

    def metrics(self):
        cap = config.steps_config()["limits"]["review_cycles"]
        with self.lock:
            runs = list(self.runs)
            tickets = [(p, t) for p, cur in self.products.items() for t in cur["tickets"].values()]
        by_step = {}
        for r in runs:
            k = r.get("step") or "?"
            by_step.setdefault(k, {})
            by_step[k][r.get("outcome")] = by_step[k].get(r.get("outcome"), 0) + 1
        lead, capped, pr_tickets, stale = [], 0, 0, 0
        for _p, t in tickets:
            rs = t.get("reports") or []
            ready = next((r for r in rs if r.get("label_after") == "ready-for-agent"), None)
            pr = next((r for r in rs if r.get("step") == "L4" and (r.get("links") or {}).get("pr")), None)
            if pr:
                pr_tickets += 1
            if ready and pr:
                try:
                    lead.append((parse_ts(pr["ts"]) - parse_ts(ready["ts"])).total_seconds() / 3600)
                except (KeyError, ValueError):
                    pass
            if sum(1 for r in rs if r.get("step") == "L6" and r.get("label_after") == "in-review") >= cap:
                capped += 1
        cost_step, cost_tier, tier_runs = {}, {}, {}
        for r in runs:
            if (r.get("summary") or "").startswith("stale claim"):
                stale += 1
            k = r.get("step") or "?"
            cost_step[k] = round(cost_step.get(k, 0.0) + _cost(r), 4)
            tier = r.get("model") or "none"
            t = tier_runs.setdefault(tier, {"runs": 0, "handed_on": 0, "cost_usd": 0.0})
            t["runs"] += 1
            t["handed_on"] += 1 if r.get("outcome") == "handed-on" else 0
            t["cost_usd"] = round(t["cost_usd"] + _cost(r), 4)
        return {"runs_by_step": by_step,
                "median_ready_to_pr_h": round(statistics.median(lead), 2) if lead else None,
                "prs": pr_tickets, "prs_hit_review_cap": capped, "stale_claims_recovered": stale,
                "cost_usd_by_step": cost_step, "by_tier": tier_runs,
                "cost_usd_total": round(sum(cost_step.values()), 4),
                "review_cap_rate": round(capped / pr_tickets, 3) if pr_tickets else None,
                "runs": len(runs)}


def _num(x):
    try:
        float(x)
        return True
    except (TypeError, ValueError):
        return False


def _cost(r):
    c = (r.get("usage") or {}).get("cost_usd")
    return float(c) if _num(c) else 0.0


def _summary_from_comment(body):
    lines = [ln for ln in body.splitlines() if ln.strip() and not ln.lstrip().startswith("<!--")]
    return "\n".join(lines[1:]) if len(lines) > 1 else ""


# ---------------------------------------------------------------- auth

def _tokens():
    raw = os.environ.get("FACTORY_DASHBOARD_TOKENS")
    f = os.environ.get("FACTORY_DASHBOARD_TOKENS_FILE")
    if not raw and f and os.path.isfile(f):
        raw = open(f).read()
    try:
        return json.loads(raw) if raw else {}
    except ValueError:
        return {}


# ---------------------------------------------------------------- HTTP

CSS = """
:root{--bg:#fafaf9;--fg:#1c1917;--mut:#78716c;--line:#e7e5e4;--card:#fff;--acc:#2563eb;--warn:#b45309;--bad:#b91c1c}
@media (prefers-color-scheme:dark){:root{--bg:#0c0a09;--fg:#f5f5f4;--mut:#a8a29e;--line:#292524;--card:#1c1917;
--acc:#60a5fa;--warn:#f59e0b;--bad:#f87171}}
body{font:14px/1.45 system-ui,sans-serif;background:var(--bg);color:var(--fg);margin:0 auto;max-width:1400px;padding:16px}
a{color:var(--acc);text-decoration:none} nav a{margin-right:14px} h1{font-size:20px} h2{font-size:16px;margin-top:24px}
table{border-collapse:collapse;width:100%} td,th{border-bottom:1px solid var(--line);padding:6px 8px;text-align:left;
vertical-align:top} th{color:var(--mut);font-weight:500}
.cols{display:grid;grid-template-columns:repeat(auto-fill,minmax(180px,1fr));gap:10px}
.col{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:8px}
.col h3{font-size:13px;margin:0 0 6px} .mut{color:var(--mut)} .tag{font:12px ui-monospace,monospace;padding:1px 6px;
border:1px solid var(--line);border-radius:10px} .bad{color:var(--bad)} .warn{color:var(--warn)}
.card{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:10px;margin:8px 0}
"""


def _page(title, body):
    nav = '<nav><a href="/">Portfolio</a><a href="/needs">Needs a person</a><a href="/runs">Runs</a>' \
          '<a href="/metrics">Metrics</a></nav>'
    return (f"<!doctype html><html><head><meta charset=utf-8><meta name=viewport content='width=device-width'>"
            f"<title>{html.escape(title)}</title><style>{CSS}</style></head><body>{nav}<h1>{html.escape(title)}</h1>"
            f"{body}</body></html>")


def _e(x):
    return html.escape(str(x if x is not None else ""))


def make_handler(view):
    class H(BaseHTTPRequestHandler):
        server_version = "factory-dashboard/1"

        def log_message(self, fmt, *args):
            if os.environ.get("FACTORY_DASHBOARD_QUIET") != "1":
                sys.stderr.write("dashboard: " + fmt % args + "\n")

        def _send(self, code, body, ctype="application/json"):
            data = body if isinstance(body, bytes) else (json.dumps(body, indent=1) if ctype == "application/json"
                                                         else body).encode()
            self.send_response(code)
            self.send_header("Content-Type", ctype + "; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _viewer_ok(self):
            user, pw = os.environ.get("FACTORY_DASHBOARD_USER"), os.environ.get("FACTORY_DASHBOARD_PASSWORD")
            if not (user and pw):
                return True
            h = self.headers.get("Authorization", "")
            want = "Basic " + base64.b64encode(f"{user}:{pw}".encode()).decode()
            if hmac.compare_digest(h, want):
                return True
            self.send_response(401)
            self.send_header("WWW-Authenticate", 'Basic realm="factory"')
            self.end_headers()
            return False

        def do_POST(self):
            path = urlparse(self.path).path
            if path != "/api/v1/reports":
                return self._send(404, {"error": "not found"})
            try:
                n = int(self.headers.get("Content-Length", "0"))
                if n > 256_000:
                    return self._send(413, {"error": "too large"})
                d = json.loads(self.rfile.read(n) or b"{}")
                assert isinstance(d, dict) and d.get("product") and d.get("ticket") and d.get("run")
            except (ValueError, AssertionError):
                return self._send(400, {"error": "need JSON with product, ticket and run"})
            toks = _tokens()
            auth = self.headers.get("Authorization", "")
            given = auth[7:].strip() if auth.startswith("Bearer ") else ""
            if toks:
                want = toks.get(d["product"])
                if not want or not hmac.compare_digest(given, want):
                    return self._send(403, {"error": "bad token for this product"})
            elif self.client_address[0] not in ("127.0.0.1", "::1"):
                return self._send(403, {"error": "no report tokens configured; only localhost may report"})
            d = {k: d[k] for k in d if k in ("v", "run", "mode", "step", "agent", "model", "outcome", "label_before",
                                               "label_after", "next", "links", "created_tickets", "duration_s",
                                               "ts", "repo", "product", "ticket", "ticket_title", "summary", "model_name", "usage")}
            view.add_report(d)
            return self._send(202, {"ok": True})

        def do_GET(self):
            if not self._viewer_ok():
                return
            parts = [x for x in urlparse(self.path).path.split("/") if x]
            try:
                if parts[:2] == ["api", "v1"]:
                    return self._api(parts[2:])
                return self._html(parts)
            except Exception as e:  # noqa: BLE001
                return self._send(500, {"error": str(e)})

        def _api(self, p):
            if p == ["products"]:
                return self._send(200, view.portfolio())
            if len(p) == 3 and p[0] == "products" and p[2] == "pipeline":
                return self._send(200, view.pipeline(p[1]))
            if len(p) == 3 and p[0] == "tickets":
                t = view.ticket(p[1], p[2])
                return self._send(200 if t else 404, t or {"error": "unknown ticket"})
            if p == ["needs-person"]:
                return self._send(200, view.needs_person())
            if p == ["runs"]:
                return self._send(200, view.recent_runs())
            if p == ["metrics"]:
                return self._send(200, view.metrics())
            if p == ["health"]:
                return self._send(200, {"ok": True})
            return self._send(404, {"error": "not found"})

        def _html(self, p):
            H = "text/html"
            if not p:
                rows = "".join(
                    f"<tr><td><a href='/p/{_e(x['product'])}'>{_e(x['product'])}</a></td>"
                    f"<td>{sum(x['by_status'].values())}</td><td class='warn'>{x['waiting_on_person']}</td>"
                    f"<td class='bad'>{x['failures_today']}</td><td>{x['throughput_today']}</td>"
                    f"<td class='mut'>{_e(x['synced_at'])}{' · <span class=bad>' + _e(x['error']) + '</span>' if x['error'] else ''}</td></tr>"
                    for x in view.portfolio())
                return self._send(200, _page("Factory", "<table><tr><th>Product</th><th>Open tickets</th>"
                                             "<th>Waiting on a person</th><th>Failures today</th><th>Done today</th>"
                                             f"<th>Synced</th></tr>{rows}</table>"), H)
            if p[0] == "p" and len(p) == 2:
                pl = view.pipeline(p[1])
                cols = ""
                for c in pl["columns"]:
                    def li(items, extra=""):
                        return "".join(f"<div><a href='/t/{_e(p[1])}/{_e(i['id'])}'>{_e(view.ref(p[1], i['id']))}</a> "
                                       f"{_e(i['title'][:60])} <span class=mut>{_e(i.get('age_h'))}h</span>"
                                       f"{(' <span class=tag>' + _e(i['run']) + '</span>') if i.get('run') else ''}"
                                       f"</div>" for i in items) or "<div class=mut>—</div>"
                    cols += (f"<div class=col><h3>{_e(c['step'])} {_e(c['name'])}</h3><div class=mut>queued</div>"
                             f"{li(c['queued'])}<div class=mut>in progress</div>{li(c['in_progress'])}"
                             f"<div class=mut>handed on</div>{li(c['output'])}</div>")
                extra = f"<p class=warn>In transition: {_e(', '.join(pl['in_transition']))}</p>" if pl["in_transition"] else ""
                return self._send(200, _page(f"{p[1]} pipeline", extra + f"<div class=cols>{cols}</div>"), H)
            if p[0] == "t" and len(p) == 3:
                t = view.ticket(p[1], p[2])
                if not t:
                    return self._send(404, _page("Not found", ""), H)
                items = "".join(
                    f"<div class=card><b>{_e(r.get('step'))}</b> · {_e(r.get('outcome'))} · "
                    f"<span class=tag>{_e(r.get('label_before'))} → {_e(r.get('label_after'))}</span> "
                    f"<span class=mut>{_e(r.get('ts'))} · {_e(r.get('agent') or 'script')} {_e(r.get('model') or '')} · "
                    f"{_e(r.get('duration_s'))}s · run {_e(r.get('run'))}</span>"
                    f"{' <span class=bad>unsigned</span>' if r.get('trusted') is False else ''}"
                    f"<div>{_e(r.get('summary'))}</div>"
                    + "".join(f"<div class=mut>{_e(k)}: {_e(v)}</div>" for k, v in (r.get("links") or {}).items())
                    + (f"<div class=mut>next: {_e(r.get('next'))}</div>" if r.get("next") else "") + "</div>"
                    for r in t["reports"])
                return self._send(200, _page(f"{view.ref(p[1], t['id'])} {t['title']}",
                                             f"<p>Status <span class=tag>{_e(t['status'])}</span> · size "
                                             f"{_e(t.get('size') or '—')}</p>{items or '<p class=mut>No reports yet.</p>'}"), H)
            if p == ["needs"]:
                rows = "".join(f"<tr><td>{_e(x['product'])}</td><td><a href='/t/{_e(x['product'])}/{_e(x['id'])}'>"
                               f"{_e(view.ref(x['product'], x['id']))}</a> {_e(x['title'])}</td><td><span class=tag>{_e(x['status'])}</span>"
                               f"</td><td>{_e(x['age_h'])}h</td></tr>" for x in view.needs_person())
                return self._send(200, _page("Needs a person", "<table><tr><th>Product</th><th>Ticket</th>"
                                             f"<th>Status</th><th>Waiting</th></tr>{rows}</table>"), H)
            if p == ["runs"]:
                rows = "".join(f"<tr><td class=mut>{_e(r.get('ts'))}</td><td>{_e(r.get('product'))}</td>"
                               f"<td>{_e(r.get('step'))}</td><td>{_e(view.ref(r.get('product'), r.get('ticket')))}</td><td>{_e(r.get('outcome'))}"
                               f"</td><td>{_e(r.get('label_after'))}</td><td>{_e(r.get('agent'))} {_e(r.get('model'))} "
                               f"{_e(r.get('model_name') or '')}</td><td>{_e(r.get('duration_s'))}s</td>"
                               f"<td>{('$%.2f' % _cost(r)) if _cost(r) else ''}</td></tr>" for r in view.recent_runs())
                return self._send(200, _page("Runs", "<table><tr><th>When</th><th>Product</th><th>Step</th>"
                                             "<th>Ticket</th><th>Outcome</th><th>Label</th><th>Agent</th>"
                                             f"<th>Time</th><th>Cost</th></tr>{rows}</table>"), H)
            if p == ["metrics"]:
                return self._send(200, _page("Metrics", f"<pre>{_e(json.dumps(view.metrics(), indent=1))}</pre>"), H)
            return self._send(404, _page("Not found", ""), H)

    return H


def serve(host, port, sync_s, products=None):
    view = View(products)
    view.sync(full=True)

    def loop():
        while True:
            time.sleep(sync_s)
            view.sync()
    threading.Thread(target=loop, daemon=True).start()
    srv = ThreadingHTTPServer((host, port), make_handler(view))
    print(f"factory dashboard on http://{host}:{port}", file=sys.stderr)
    srv.serve_forever()
