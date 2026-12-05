"""Step reports (C-data §6, BR-16): the report comment on the ticket is the record; the dashboard
gets the same data as a best-effort live update; the local run log is for debugging only."""
import json
import os
import re
import urllib.request
from datetime import datetime, timezone

from . import config, markers

NEXT = {}  # status -> step that consumes it


def _consumer(status):
    if not NEXT:
        for st, d in config.steps_config()["statuses"].items():
            NEXT[st] = d.get("consumer")
    return NEXT.get(status)


# What a person does when the factory hands a ticket to them, by the status it lands in.
ACTION = {
    "needs-info": "Answer the questions below in a comment. The factory picks the ticket up again by itself.",
    "ready-for-human": "A developer takes this ticket on. The details below say what to do.",
    "needs-human": "Read why below and sort out what stopped the factory, then set the status it should go on from.",
    "awaiting-merge": "Review and merge the PR.",
    "test-failed": "Look at the failing tests below and decide: fix them, or send the ticket back.",
    "awaiting-deploy": "Deploy the release.",
    "deploy-failed": "Check the failed deploy below.",
}
# Who acts next, for consumers that are not a step.
WHO = {"reporter": "the reporter", "people": "a person", "product-owner": "the product owner",
       "reviewer": "a reviewer", "operator": "an operator", "supervisor": "the factory, once its blockers are done"}
LINK = {"pr": "PR", "mr": "MR", "ci": "CI"}
BR = "  \n"   # a Markdown hard line break


def build(step, run, mode, outcome, label_before, label_after, summary, agent=None, model=None,
          links=None, created=None, duration_s=0, repo=None, extra=None, details=None, size=None):
    """The report comment (Markdown) and its data. `details` is the agent's own text (a brief, a
    design, questions), shown under its own heading; the whole comment is one per run."""
    nxt = _consumer(label_after) if label_after else None
    data = {"v": 1, "run": run, "mode": mode, "step": step, "agent": agent, "model": model,
            "outcome": outcome, "label_before": label_before, "label_after": label_after, "next": nxt,
            "links": links or {}, "created_tickets": created or [], "duration_s": duration_s,
            "ts": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
    if repo:
        data["repo"] = repo
    if size:
        data["size"] = size
    if extra:
        data.update(extra)
    icon, verdict = _headline(outcome, label_after, nxt)
    lines = [f"{icon} **{_step_name(step)}** · {verdict}"]
    if label_after:
        status = f"`{label_before}` → `{label_after}`" if label_before and label_before != label_after \
            else f"`{label_after}`"
        lines.append(f"**Status:** {status} · **Next:** {_next(nxt)}")
    facts = [f"**Repo:** {repo}"] if repo else []
    if size:
        facts.append(f"**Size:** {size}")
    facts.append(f"**Run:** `{run}`" + "".join(f" · {x}" for x in _run_facts(agent, data, duration_s)))
    lines.append(" · ".join(facts))
    parts = [BR.join(lines)]
    if (summary or "").strip():
        parts.append("#### Summary\n" + summary.strip())
    if label_after in ACTION and outcome != "failed":
        parts.append("#### Action needed\n" + ACTION[label_after])
    if (details or "").strip():
        parts.append("#### Details\n" + demote(details.strip()))
    refs = [f"- **{LINK.get(k) or k.replace('_', ' ').capitalize()}:** {v}" for k, v in (links or {}).items()
            if v and not isinstance(v, (list, dict))]
    made = [c["id"] for c in created or [] if c.get("created")]
    known = [c["id"] for c in created or [] if not c.get("created")]
    if made:
        refs.append("- **Created:** " + ", ".join(made))
    if known:
        refs.append("- **Already filed:** " + ", ".join(known))
    if refs:
        parts.append("#### Links\n" + "\n".join(refs))
    return "\n\n".join(parts) + "\n" + markers.fmt_json("report", data) + "\n", data


def release_text(step, run, reason, attempt=None, limit=None):
    """The comment a failed attempt leaves before the ticket goes back to its queue."""
    n = f"attempt {attempt} of {limit}" if attempt and limit else f"attempt {attempt}" if attempt else "the run"
    return (f"\u26a0\ufe0f **{_step_name(step)}** · {n} failed, the factory will retry" + BR
            + f"**Run:** `{run}`\n\n#### Reason\n{(reason or '').strip()}\n")


def claim_text(step, run):
    """The claim comment while a run works; the run deletes it when it ends."""
    return f"\u23f3 **{_step_name(step)}** is working on this ticket (run `{run}`).\n"


def demote(md):
    """The agent's headings sit under the comment's `#### Details`: its top level becomes `#####`."""
    lines, fence, heads = md.split("\n"), False, []
    for i, line in enumerate(lines):
        if line.lstrip().startswith(("```", "~~~")):
            fence = not fence
        m = None if fence else re.match(r"^(#{1,6})(\s+.*)$", line)
        if m:
            heads.append((i, len(m.group(1)), m.group(2)))
    top = min((n for _, n, _ in heads), default=1)
    for i, n, rest in heads:
        lines[i] = "#" * min(6, 5 + n - top) + rest
    return "\n".join(lines)


def _step_name(step):
    if step == "supervisor":
        return "Supervisor"
    try:
        return f"{step} {config.step_def(step)['name']}"
    except (KeyError, TypeError):
        return str(step)


def _headline(outcome, label_after, nxt):
    if outcome == "failed":
        return "\u26a0\ufe0f", f"failed; back to `{label_after}`" if label_after else "failed"
    if label_after == "done":
        return "\U0001F3C1", "ticket done"
    if label_after == "wontfix":
        return "\U0001F6AB", "closed as won't fix"
    if label_after == "blocked":
        return "\u23f8\ufe0f", "blocked"
    if outcome == "to-human" or (nxt and not nxt.startswith("L") and nxt != "none"):
        return "\U0001F64B", "needs a person"
    if not label_after:
        return "\u2139\ufe0f", outcome
    return "\u2705", "handed on"


def _next(nxt):
    if not nxt or nxt == "none":
        return "nothing, the ticket is closed"
    if nxt.startswith("L"):
        return f"{_step_name(nxt)} (the factory)"
    return WHO.get(nxt, nxt)


def _run_facts(agent, data, duration_s):
    out = []
    who = " ".join(x for x in (agent, data.get("model_name")) if x)
    if who:
        out.append(who)
    if duration_s:
        out.append(f"{duration_s // 60} min {duration_s % 60} s" if duration_s >= 60 else f"{duration_s} s")
    cost = (data.get("usage") or {}).get("cost_usd")
    if cost:
        out.append(f"${cost:.2f}")
    return out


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
