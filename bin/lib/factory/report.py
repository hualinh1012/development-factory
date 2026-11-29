"""Step reports (C-data §6, BR-16): the report comment on the ticket is the record; the dashboard
gets the same data as a best-effort live update; the local run log is for debugging only."""
import json
import os
import urllib.request
from datetime import datetime, timezone

from . import config, markers

NEXT = {}  # status -> step that consumes it


def _consumer(status):
    if not NEXT:
        for st, d in config.steps_config()["statuses"].items():
            NEXT[st] = d.get("consumer")
    return NEXT.get(status)


def build(step, run, mode, outcome, label_before, label_after, summary, agent=None, model=None,
          links=None, created=None, duration_s=0, repo=None, extra=None):
    sdef = config.step_def(step) if step != "supervisor" else {"name": "Supervisor"}
    nxt = _consumer(label_after) if label_after else None
    data = {"v": 1, "run": run, "mode": mode, "step": step, "agent": agent, "model": model,
            "outcome": outcome, "label_before": label_before, "label_after": label_after, "next": nxt,
            "links": links or {}, "created_tickets": created or [], "duration_s": duration_s,
            "ts": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
    if repo:
        data["repo"] = repo
    if extra:
        data.update(extra)
    if label_after:
        head = f"**{step} {sdef['name']}** · {_verb(outcome)} `{label_after}`"
        if nxt and nxt.startswith("L"):
            head += f" → next: **{nxt} {config.step_def(nxt)['name']}**"
        elif nxt and nxt not in ("none",):
            head += f" → waiting on: **{nxt}**"
    else:
        head = f"**{step} {sdef['name']}** · {outcome}"
    text = f"{head}\n{(summary or '').strip()}\n"
    if links:
        text += "".join(f"- {k}: {v}\n" for k, v in links.items())
    return text + markers.fmt_json("report", data) + "\n", data


def _verb(outcome):
    return {"handed-on": "set", "to-human": "handed to a person:", "failed": "failed; back to"}.get(outcome, "set")


def notify(product, ticket, title, data, summary):
    """POST the report to the dashboard. Best-effort: never raises, never retries."""
    url = os.environ.get("FACTORY_DASHBOARD_URL")
    if not url:
        return False
    body = dict(data, product=product, ticket=str(ticket), ticket_title=title, summary=summary)
    req = urllib.request.Request(url.rstrip("/") + "/api/v1/reports", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json",
                                          "Authorization": "Bearer " + os.environ.get("FACTORY_DASHBOARD_TOKEN", "")},
                                 method="POST")
    try:
        urllib.request.urlopen(req, timeout=5).read()
        return True
    except Exception:
        return False


def runlog(record):
    d = os.environ.get("FACTORY_RUNS_DIR") or os.path.join(config.FACTORY, "runs")
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, datetime.now(timezone.utc).strftime("%Y-%m-%d") + ".jsonl"), "a") as f:
        f.write(json.dumps(record, separators=(",", ":")) + "\n")
