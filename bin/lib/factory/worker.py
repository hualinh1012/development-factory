"""The step worker (C-app §3): one pass of one step for one product.

find candidates → claim one → run it (agent through bin/factory-run, or a script) → validate the
result → create requested tickets → set the output label → report. Only the worker sets status
labels (BR-19); agents end their run by writing result.json in the run's result folder.
"""
import json
import os
import re
import secrets
import shutil
import subprocess
import time

from . import config, githost, markers, report, workdir
from .config import TIERS
from .trackers import load as load_tracker
from .trackers.base import now_iso

# Environment the agent must never inherit (D §3, D16).
SCRUB = ("FACTORY_SIGNING_KEY", "FACTORY_SIGNING_KEY_OLD", "FACTORY_SIGNING_KEY_CMD", "FACTORY_GH_TOKEN", "FACTORY_JIRA_EMAIL", "FACTORY_JIRA_API_TOKEN", "FACTORY_GITLAB_TOKEN", "FACTORY_DASHBOARD_TOKEN", "GH_APP_PRIVATE_KEY", "FACTORY_APP_PRIVATE_KEY")
TRANSIENT = {"intake", "triaging", "designing", "implementing", "reviewing", "fixing", "merging", "harvesting",
             "testing", "deploying", "verifying"}


def new_run_id():
    return "r-" + secrets.token_hex(4)


def work_root():
    return os.environ.get("FACTORY_WORK_DIR") or os.path.join(os.environ.get("TMPDIR", "/tmp"), "factory-work")


def plain(text):
    """Agent text as the worker posts it: it can't carry factory markers of its own."""
    return re.sub(r"<!--(\s*)factory:", r"<!--\1not-factory:", text or "")


DISCLAIMER = "> *Written by an AI agent in a factory run.*"


def disclosed(text):
    """The text under the factory's AI disclaimer, once, whatever disclaimer the agent wrote."""
    body = re.sub(r"\A(\s*>\s*\*[^\n]*\bAI\b[^\n]*\*[ \t]*(\n|\Z))+", "", plain(text)).strip()
    return f"{DISCLAIMER}\n\n{body}"


def with_mirror_log(tracker, summary):
    """`summary` plus the tracker-status mirror failures not reported yet (the mirror is best effort)."""
    log = getattr(tracker, "mirror_log", None)
    if not log:
        return summary
    lines = list(log)
    del log[:]
    return (summary + "\n\n" + "\n".join(lines)).strip()


class StepError(Exception):
    pass


class Worker:
    def __init__(self, step, product, agent=None, mode="local", run=None, tracker=None, allow_disabled=False):
        self.step = step
        self.sdef = config.step_def(step)
        self.ws = config.Workspace.for_product(product, allow_disabled=allow_disabled)
        self.product = product
        self.agent = agent
        self.mode = mode
        self.run = run or new_run_id()
        self.tracker = tracker or load_tracker(self.ws)
        self.started = time.time()
        self.review_pr = None          # L5: the PR before_review() picked

    # ------------------------------------------------------------ helpers
    def _runlog(self, ticket, outcome, status_after=None, claim="won", exit_code=0, model=None, repo=None):
        report.runlog({"ts": now_iso(),
                       "run": self.run, "mode": self.mode, "product": self.product, "step": self.step,
                       "ticket": str(ticket) if ticket else "", "repo": repo or "", "agent": self.agent or "",
                       "model": model or "", "factory_version": _factory_version(), "claim": claim,
                       "duration_s": int(time.time() - self.started), "outcome": outcome,
                       "status_after": status_after or "", "exit_code": exit_code})

    def reports(self, ticket, step=None):
        rs = markers.in_comments(ticket.get("comments", []), "report", trusted_only=True)
        return [r for r in rs if step is None or r.get("step") == step]

    def attempts(self, ticket):
        """Failed runs of this step since the ticket was last handed on."""
        comments = ticket.get("comments", [])
        last = -1
        for i, c in enumerate(comments):
            if any(m.kind == "report" and m.trusted() for m in markers.parse(c.get("body", ""))):
                last = i
        rel = markers.in_comments(comments[last + 1:], "release", trusted_only=True)
        return sum(1 for r in rel if r.get("step") == self.step)

    def max_attempts(self):
        if self.step == "L4":
            return self.ws.policy.limits["implement_attempts"]
        return int(self.sdef.get("max_attempts", 2))

    def generation(self, ticket):
        for m in markers.parse(ticket.get("body", "")):
            if m.kind == "origin" and m.trusted():
                try:
                    return int(m.get("generation", 0))
                except ValueError:
                    return 0
        return 0

    def factory_readies(self, ticket):
        """True unless the ticket's repo says a person un-drafts its PRs (repos.yaml `pr.ready: person`)."""
        repo = self.repo_of(ticket)
        return not repo or self.ws.repo_pr_ready(repo) == "factory"

    def base_of(self, ticket, repo):
        """The branch a ticket's work targets: its parent's branch, named after the parent's id, when the
        repo sets `subtask_branch: parent` and the ticket has a parent; else the repo's `branch`."""
        r = self.ws.repo(repo or "") or {}
        if r.get("subtask_branch") == "parent" and ticket.get("parent"):
            return str(ticket["parent"])
        return r.get("branch") or "main"

    def repo_of(self, ticket):
        for r in reversed(self.reports(ticket)):
            if r.get("repo") and self.ws.repo(r["repo"]):
                return r["repo"]
        for text in [ticket.get("body") or ""] + [c.get("body", "") for c in ticket.get("comments", [])]:
            m = re.search(r"Target repo:\s*`?([A-Za-z0-9][A-Za-z0-9._-]*)`?", text)
            if m and self.ws.repo(m.group(1)):
                return m.group(1)
        repos = self.ws.repos_yaml.get("repos") or []
        return repos[0]["name"] if len(repos) == 1 else None

    def pr_of(self, ticket):
        for r in reversed(self.reports(ticket)):
            pr = (r.get("links") or {}).get("pr")
            if pr:
                return pr
        return None

    def prs_of(self, ticket):
        """Every PR on record for the ticket. `pr_of` is the one the pipeline is working on."""
        out = []
        for r in self.reports(ticket):
            ln = r.get("links") or {}
            for u in (ln.get("prs") or []) + ([ln["pr"]] if ln.get("pr") else []):
                if u not in out:
                    out.append(u)
        return out

    def find_prs(self, ticket):
        """PRs a person made for this ticket: named in a person's comment, or found on the git host (linked
        for GitHub tracker + GitHub host, else searched by the ticket's ref). Only the product's own repos count."""
        own = []   # (host name, lowercased repo path, repo config)
        for r in self.ws.repos_yaml.get("repos") or []:
            m = re.match(r"^https?://[^/]+/(.+?)(?:\.git)?/?$", r.get("url") or "", re.I)
            try:
                host = githost.for_repo(r)
            except (config.ConfigError, githost.GitHostError):
                continue
            if m:
                own.append((host.name, m.group(1).lower(), r, host))
        keys = {(n, p) for n, p, _, _ in own}

        def is_own(url):
            try:
                host = githost.for_url(url)
            except githost.GitHostError:
                return False
            parsed = host.parse_pr_url(url)
            return bool(parsed) and (host.name, parsed[0].lower()) in keys

        urls = []
        for c in ticket.get("comments", []):
            if not markers.parse(c.get("body", "")):
                urls += [u.rstrip(".,;:)") for u in re.findall(r"https?://[^\s<>\]\"']+", c.get("body", ""))]
        canon = []
        for u in urls:
            try:
                u = githost.for_url(u).canonical_url(u)
            except githost.GitHostError:
                u = None
            if u and is_own(u):
                canon.append(u)
        urls = canon
        tracker_type = self.ws.tracker_cfg.get("type")
        for name, path, r, host in own:
            if name == "github" and tracker_type in ("github", "local"):
                continue   # as before: GitHub tracker links PRs itself; a local ticket's "#n" says nothing on GitHub
            urls += host.search_prs(path, self.tracker.ref(ticket["id"]))   # `#12` stays a number, not a word
        if tracker_type == "github":
            urls += [u for u in githost.linked_prs(self.ws.tracker_cfg["repo"], ticket["id"]) if is_own(u)]
        out = []
        for u in urls:
            if u not in out:
                out.append(u)
        return out

    def before_review(self, ticket):
        """L5's mechanical checks. Returns (result, None) when no review is needed, else (None, the PR to
        review). Covers tickets a person implemented, which have no L4 report."""
        prs = self.prs_of(ticket) or self.find_prs(ticket)
        if not prs:
            return {"label": "needs-human", "outcome": "to-human", "summary": "No PR is linked to this ticket. "
                    "Comment the PR's URL here, then set `in-review` again."}, None
        if not all(u.startswith("https://") for u in prs):
            return None, None
        links = {"prs": prs}
        infos = [(u, githost.for_url(u).pr_info(u)) for u in prs]
        live = [(u, i) for u, i in infos if i["state"] != "CLOSED"]
        if not live:
            return {"label": "needs-human", "outcome": "to-human", "links": links,
                    "summary": "Every PR of this ticket was closed without merging."}, None
        todo = [(u, i) for u, i in live if i["state"] != "MERGED"]
        if not todo:
            return {"label": "merged", "outcome": "handed-on", "links": dict(links, pr=live[-1][0]),
                    "summary": "A person merged every PR of this ticket: " + ", ".join(u for u, _ in live) + "."}, None
        repo = self.repo_of(ticket)
        base = self.base_of(ticket, repo) if self.ws.repo(repo or "") else None
        wrong = [f"{u} targets `{i['base']}`" for u, i in todo if base and i["base"] and i["base"] != base]
        if wrong:
            return {"label": "needs-human", "outcome": "to-human", "links": links,
                    "summary": f"{'; '.join(wrong)}; this repo's PRs target `{base}`. Retarget, then set `in-review`."}, None
        for u, i in todo:
            v = self.verdict(i)
            if not v or v.get("sha") != i["head"] or v.get("value") != "approve":
                return None, u
        return {"label": "approved", "outcome": "handed-on", "links": dict(links, pr=todo[0][0]),
                "summary": "L5 already approved the head of every open PR of this ticket."}, None

    @staticmethod
    def verdict(info):
        vs = [m for c in info["comments"] for m in markers.parse(c["body"]) if m.kind == "verdict" and m.trusted()]
        return vs[-1] if vs else None

    def protected_hits(self, info, repo=None):
        return [f for f in info["files"] if config.glob_match(f, self.ws.protected_globs(repo))]

    # ------------------------------------------------------------ model tier (C-app §5)
    def model_for(self, ticket):
        pol = self.ws.policy.model(self.step)
        pin = (pol.get("pin") or {}).get(self.agent or "")
        tier = pol.get("tier") or self.sdef.get("tier", "medium")
        if tier == "none":
            return None, None
        if tier == "by-complexity" or pol.get("by_complexity"):
            mapping = pol.get("by_complexity") or {"low": "small", "medium": "medium", "high": "large"}
            tier = "medium"
            if self.step == "L4":
                designs = [r.get("design") for r in self.reports(ticket, "L3") if r.get("design")]
                if designs:
                    d = designs[-1]
                    tier = mapping.get(d.get("complexity"), "medium")
                    if tier == "small" and int(d.get("open_points") or 0) > 0:
                        tier = "medium"
            elif self.step == "L6":
                prior = [r.get("model", "") for r in self.reports(ticket) if r.get("step") in ("L4", "L6")]
                prior = [p[5:] for p in prior if p.startswith("tier:") and p[5:] in TIERS]
                if prior:
                    tier = max(prior, key=TIERS.index)
        if tier not in TIERS:
            tier = "medium"
        tier = TIERS[min(len(TIERS) - 1, TIERS.index(tier) + self.attempts(ticket))]  # escalate on retry
        return tier, pin

    # ------------------------------------------------------------ pass
    def run_pass(self, ticket_id=None):
        mode = self.ws.policy.mode(self.step)
        if mode == "off" or (mode == "human" and not self.sdef.get("on_human")):
            self._runlog(None, "nothing-to-do", claim="none")
            return {"outcome": "nothing-to-do", "reason": f"step mode is {mode}"}
        if self.sdef.get("batch"):
            return self.batch_pass(mode)
        ticket = self.claim_one(ticket_id)
        if not ticket:
            self._runlog(None, "nothing-to-do", claim="none")
            return {"outcome": "nothing-to-do"}
        return self.execute(ticket, mode)

    def claim_one(self, ticket_id=None):
        inp, wk = self.sdef["input"][0], self.sdef["working"][0]
        if ticket_id and inp != "none":
            # Read a named ticket directly: a queue search can lag a label change (Jira's index)
            # or stop at the limit. Intake (none) keeps the search, which applies the intake rule.
            t = self.tracker.get(ticket_id)
            cands = [t] if t.get("state", "open") == "open" and t["status"] == inp else []
        else:
            cands = self.tracker.list(inp, limit=20)
            if ticket_id:
                cands = [t for t in cands if t["id"] == str(ticket_id)]
        for t in cands:
            if self.tracker.claim(t["id"], inp, wk, self.step, self.run):
                return self.tracker.get(t["id"])
            self._runlog(t["id"], "lost-claim", claim="lost")
        return None

    def execute(self, ticket, mode=None):
        mode = mode or self.ws.policy.mode(self.step)
        inp = self.sdef["input"][0]
        if mode == "human" and self.step == "L8":
            try:
                return self.hand_on(ticket, self.human_L8(ticket), inp)
            except Exception as e:  # noqa: BLE001 - an unreadable PR releases the claim
                return self.fail(ticket, f"{type(e).__name__}: {e}")
        if mode == "human":
            return self.hand_on(ticket, {"outcome": "to-human", "label": self.sdef["on_human"],
                                         "summary": f"The product's policy says a person does {self.step} "
                                                    f"{self.sdef['name']}."}, inp)
        if self.step == "L6":
            cycles = sum(1 for r in self.reports(ticket, "L6") if r.get("label_after") == "in-review")
            if cycles >= self.ws.policy.limits["review_cycles"]:
                return self.hand_on(ticket, {"outcome": "to-human", "label": "needs-human",
                                             "summary": f"Review loop cap reached ({cycles} fix cycles)."}, inp)
        if self.step == "L3":
            # an agent may only implement eligible sizes (BR-13): stop a larger ticket before a design run
            size = self.tracker.size(ticket)
            if size and size not in self.ws.policy.eligible_sizes:
                return self.hand_on(ticket, {"outcome": "to-human", "label": "needs-human",
                                             "summary": f"The ticket is size {size}; agents take only "
                                                        f"{'/'.join(self.ws.policy.eligible_sizes)}. A person "
                                                        f"implements it, re-sizes it, or splits it into smaller "
                                                        f"tickets."}, inp)
        if self.step == "L5":
            try:
                r, self.review_pr = self.before_review(ticket)
            except githost.GitHostError as e:
                return self.fail(ticket, str(e))
            if r:
                return self.hand_on(ticket, r, inp)
        if self.sdef["runner"] == "script":
            try:
                result = getattr(self, "script_" + self.step)(ticket)
            except Exception as e:  # noqa: BLE001 - a script failure releases the claim
                return self.fail(ticket, f"{type(e).__name__}: {e}")
            return self.hand_on(ticket, result, inp)
        return self.run_agent(ticket)

    # ------------------------------------------------------------ agent runs
    def prepare(self, ticket):
        """Run folder, target folder and model for an agent run. Used by the pass and the local conductor."""
        rd = os.path.join(work_root(), self.product, self.run)
        res = os.path.join(rd, "result")
        os.makedirs(res, exist_ok=True)
        repo = self.repo_of(ticket) if self.sdef.get("needs_repo") else None
        if self.sdef.get("needs_repo") and not repo:
            raise StepError("the ticket names no target repo (L2 records it)")
        tier, pin = self.model_for(ticket)
        info = {"run": self.run, "step": self.step, "product": self.product, "ticket": ticket["id"],
                "title": ticket.get("title", ""), "repo": repo, "tier": tier, "model": pin,
                "result_dir": res, "skill": self.sdef["skill"],
                "folder": self.ws.path, "repo_dir": None, "base": None, "pr_branch": None,
                "input": self.sdef["input"][0], "working": self.sdef["working"][0], "started": time.time()}
        try:
            if repo:
                self._checkout(ticket, info, rd)
        except Exception:
            self._cleanup(info)
            raise
        with open(os.path.join(rd, "claim.json"), "w") as f:
            json.dump(info, f, indent=1)
        self._snapshots(ticket, res)
        return info

    def _snapshots(self, ticket, res):
        """What an agent reads instead of the tracker: the ticket with its comments, and for the steps that
        look for duplicates (L2, L7) the open tickets. A listing that fails writes [] and the run goes on."""
        try:
            t = self.tracker.get(ticket["id"])
        except Exception:
            t = ticket
        with open(os.path.join(res, "ticket.json"), "w") as f:
            json.dump(t, f, indent=1)
        if self.step not in ("L2", "L7"):
            return
        try:
            seen, rows = set(), []
            for x in self.tracker.list_all() + self.tracker.list("none"):
                if x["id"] not in seen:
                    seen.add(x["id"])
                    rows.append({"id": x["id"], "title": x.get("title", ""), "labels": x.get("labels", [])})
        except Exception:
            rows = []
        with open(os.path.join(res, "open-tickets.json"), "w") as f:
            json.dump(rows, f, indent=1)

    def _checkout(self, ticket, info, rd):
        """The run's own worktree: the PR's head for L5 and L6, the base branch for the rest. Steps that
        read a PR also get its reviews, comments and inline threads as pr-review.json."""
        src = self.ws.repo_dir(info["repo"])
        base = self.base_of(ticket, info["repo"])
        branch = (self.ws.repo(info["repo"]) or {}).get("branch") or "main"
        if base != branch:
            workdir.ensure_branch(src, base, branch)
        url, pr, pr_url = None, None, None
        if self.step in ("L5", "L6", "L7"):
            url = self.review_pr or self.pr_of(ticket)
            urls = [u for u in self.prs_of(ticket) if u != url] if self.step == "L7" else []
            recs = []
            for u in ([url] if url else []) + urls:
                if u.startswith("https://"):
                    i = githost.for_url(u).pr_info(u)
                    pr, pr_url = pr or i, pr_url or u
                    recs.append({"pr": u, "head": i["head"], "reviews": i["reviews"], "comments": i["comments"],
                                 "threads": githost.for_url(u).review_threads(u)})
            if recs:
                with open(os.path.join(info["result_dir"], "pr-review.json"), "w") as f:
                    json.dump(recs[0] if len(recs) == 1 else dict(recs[0], others=recs[1:]), f, indent=1)
                info["pr"] = recs[0]["pr"]
                if self.step == "L5":
                    info["prs"] = self.prs_of(ticket) or self.find_prs(ticket)
        at_head = pr and self.step in ("L5", "L6")
        sha = workdir.resolve(src, base, pr["number"] if at_head else None,
                              pr_ref=githost.for_url(pr_url).pr_ref(pr["number"]) if at_head else None)
        info.update(base=base, repo_dir=src, pr_branch=pr["branch"] if at_head else None)
        info["folder"] = workdir.add(src, os.path.join(rd, "tree"), sha)

    def run_facts(self, info):
        """What actually ran (C-app §5 "Recorded"): the model name and usage the launcher wrote to
        run.json, else the model the adapter maps the tier to."""
        if not info:
            return {}
        facts = {}
        p = os.path.join(os.path.dirname(info["result_dir"]), "run.json")
        try:
            rj = json.load(open(p))
            facts["model_name"] = rj.get("model_name") or "default"
            if rj.get("usage"):
                facts["usage"] = rj["usage"]
        except (OSError, ValueError):
            name = info.get("model") or self.tier_model(info.get("tier"))
            if name:
                facts["model_name"] = name
        return facts

    def tier_model(self, tier):
        if not (tier and self.agent):
            return None
        p = os.path.join(config.FACTORY, "adapters", self.agent, "models.yaml")
        try:
            return ((config.load_yaml(p).get("tiers") or {}).get(tier)) or None
        except config.ConfigError:
            return None

    def run_agent(self, ticket):
        try:
            info = self.prepare(ticket)
        except StepError as e:
            return self.hand_on(ticket, {"outcome": "to-human", "label": "needs-human", "summary": str(e)},
                                self.sdef["input"][0])
        except (workdir.WorkdirError, githost.GitHostError) as e:
            return self.fail(ticket, str(e))
        if not self.agent:
            return self.fail(ticket, "no agent given for an agent step", info)
        cmd = [os.path.join(config.FACTORY, "bin", "factory-run"), "--agent", self.agent, "--step", self.step,
               "--ticket", ticket["id"], "--run", self.run]
        if info["tier"]:
            cmd += ["--tier", info["tier"]]
        if info["model"]:
            cmd += ["--model", info["model"]]
        cmd.append(self.product + ("/" + info["repo"] if info["repo"] else ""))
        env = {k: v for k, v in os.environ.items() if k not in SCRUB}
        env.update(FACTORY_RESULT_DIR=info["result_dir"], FACTORY_WORKER="1",
                   FACTORY_PRODUCTS_DIR=config.products_dir())
        code = subprocess.run(cmd, env=env).returncode
        if code == 124:
            return self.fail(ticket, "the run hit its time limit", info, outcome="timeout")
        if code == 127:
            return self.fail(ticket, f"agent '{self.agent}' is not installed", info, outcome="agent-missing")
        return self.complete(ticket, info, exit_code=code)

    def complete(self, ticket, info, exit_code=0):
        """Validate the agent's result.json and hand the ticket on, or release it."""
        ticket = self.tracker.get(ticket["id"])
        if ticket["in_transition"] or ticket["status"] != info["working"]:
            self._runlog(ticket["id"], "lost-claim", claim="lost")
            self._cleanup(info)
            return {"outcome": "lost-claim", "reason": f"ticket is now {ticket['status']}"}
        self.started = min(self.started, info.get("started") or self.started)
        path = os.path.join(info["result_dir"], "result.json")
        if exit_code != 0 and not os.path.isfile(path):
            return self.fail(ticket, f"the agent exited with code {exit_code} and wrote no result", info)
        try:
            result = json.load(open(path))
            self.validate(result, ticket, info)
        except (OSError, ValueError, StepError) as e:
            return self.fail(ticket, f"invalid result.json: {e}", info)
        return self.hand_on(ticket, result, info["input"], info)

    def validate(self, r, ticket, info):
        if not isinstance(r, dict):
            raise StepError("not a JSON object")
        allowed = set(self.sdef["outputs"]) | {"needs-human"}
        if r.get("label") not in allowed:
            raise StepError(f"label '{r.get('label')}' is not an output of {self.step} ({', '.join(sorted(allowed))})")
        if not r.get("summary"):
            sm = os.path.join(info["result_dir"], "summary.md")
            r["summary"] = open(sm).read().strip() if os.path.isfile(sm) else ""
        if not r["summary"]:
            raise StepError("summary is empty")
        r.setdefault("outcome", "to-human" if r["label"] in ("needs-human",) else "handed-on")
        lab = r["label"]
        if r.get("comment_file"):
            r["comment"] = self._result_file(info, r["comment_file"], "comment_file")
        if r.get("comment") is not None and not isinstance(r["comment"], str):
            raise StepError("comment must be text")
        r["comment"] = (r.get("comment") or "").strip()
        if self.step == "L2" and lab == "needs-info" and not r["comment"]:
            raise StepError("needs-info needs `comment` or `comment_file`: the questions for the reporter")
        if self.step == "L2" and lab == "ready-for-agent":
            if not self.ws.repo(r.get("repo") or ""):
                raise StepError("ready-for-agent needs `repo`, one of the repos in repos.yaml")
            if r.get("size") not in config.steps_config()["sizes"]:
                raise StepError("ready-for-agent needs `size` (XS, S, M, L)")
        if self.step == "L3" and lab == "planned":
            d = r.get("design") or {}
            if d.get("complexity") not in ("low", "medium", "high"):
                raise StepError("planned needs design.complexity (low, medium, high)")
            d["open_points"] = int(d.get("open_points") or 0)
        if self.step == "L3" and lab == "blocked" and not r.get("blocked_by"):
            raise StepError("blocked needs blocked_by (ticket ids)")
        if self.step == "L4" and lab == "in-review" and not (r.get("links") or {}).get("pr"):
            raise StepError("in-review needs links.pr")
        if (self.step == "L4" and lab == "in-review" and r["links"]["pr"].startswith("https://")
                and self.factory_readies(ticket)):
            try:  # factory PRs are never drafts: a person must be able to merge an approved one as it is
                if githost.for_url(r["links"]["pr"]).pr_info(r["links"]["pr"])["draft"]:
                    githost.for_url(r["links"]["pr"]).mark_ready(r["links"]["pr"])
            except githost.GitHostError as e:
                raise StepError(f"could not mark the PR ready for review: {e}") from e
        if self.step == "L5" and lab in ("approved", "changes-requested"):
            v = r.get("verdict") or {}
            want = "approve" if lab == "approved" else "request-changes"
            if v.get("value") != want or not v.get("sha"):
                raise StepError(f"{lab} needs verdict.value={want} and verdict.sha")
            if lab == "approved" and v.get("merge_risk") not in ("two-way", "one-way"):
                raise StepError("approved needs verdict.merge_risk (two-way or one-way)")
            pr = info.get("pr") or (r.get("links") or {}).get("pr") or self.pr_of(ticket)
            if not pr:
                raise StepError("no PR to attach the verdict to")
            r.setdefault("links", {})["pr"] = pr
            if pr.startswith("https://"):
                head = githost.for_url(pr).pr_info(pr)["head"]
                if head != v["sha"]:
                    raise StepError(f"verdict is for {v['sha'][:7]} but the PR head is {str(head)[:7]}")
        for i, c in enumerate(r.get("create_tickets") or []):
            if not c.get("title"):
                raise StepError(f"create_tickets[{i}] has no title")
            if self.step in ("L7", "L9", "L10") and not c.get("fingerprint"):
                raise StepError(f"create_tickets[{i}] needs a fingerprint")
            if c.get("body_file"):
                c["body"] = self._result_file(info, c["body_file"], f"create_tickets[{i}].body_file")

    @staticmethod
    def _result_file(info, name, field):
        p = os.path.realpath(os.path.join(info["result_dir"], name))
        if not p.startswith(os.path.realpath(info["result_dir"]) + os.sep):
            raise StepError(f"{field} must be inside the result folder")
        try:
            return open(p).read()
        except OSError as e:
            raise StepError(f"{field}: {e.strerror}") from e

    # ------------------------------------------------------------ hand on / fail
    def hand_on(self, ticket, r, label_before, info=None, marks=()):
        """`marks`: extra worker markers for the report comment (never from the agent's result)."""
        tid = ticket["id"]
        lab, summary = r["label"], plain(r.get("summary", "")).strip()
        extra, notes = {}, []
        # mechanical gates on L2's decision (BR-2, BR-6, BR-10)
        if self.step == "L2":
            if lab == "needs-info":
                rounds = sum(1 for x in self.reports(ticket, "L2") if x.get("label_after") == "needs-info")
                if rounds >= self.ws.policy.limits["clarification_rounds"]:
                    lab, r["outcome"] = "needs-human", "to-human"
                    notes.append(f"Clarification limit reached ({rounds} rounds).")
            if lab == "ready-for-agent":
                if r.get("size") not in self.ws.policy.eligible_sizes:
                    lab = "ready-for-human"
                    notes.append(f"Size {r.get('size')} is not eligible for agents "
                                 f"({'/'.join(self.ws.policy.eligible_sizes)}).")
                if self.generation(ticket) > self.ws.policy.limits["generation"]:
                    lab = "ready-for-human"
                    notes.append(f"Generation {self.generation(ticket)} is above the limit "
                                 f"{self.ws.policy.limits['generation']}.")
            if r.get("size") in config.steps_config()["sizes"]:
                old = [lb for lb in ticket.get("labels", []) if lb in self.ws.size_of_label]
                self.tracker.add_labels(tid, [self.ws.labels["size:" + r["size"]]])
                for lb in old:
                    if lb != self.ws.labels["size:" + r["size"]]:
                        self.tracker._remove_label(tid, lb)
        if self.step == "L5" and info and r.get("verdict"):
            pr = r["links"]["pr"]
            r["links"]["prs"] = info.get("prs") or None
            if pr.startswith("https://"):
                if lab == "changes-requested":
                    hits = self.protected_hits(githost.for_url(pr).pr_info(pr), info.get("repo"))
                    if hits:
                        lab, r["outcome"] = "needs-human", "to-human"
                        notes.append(f"The PR touches paths agents may not edit ({', '.join(hits[:3])}), so the "
                                     "changes are a person's. Set `in-review` when they are done.")
                elif any(self._needs_review(u) for u in info.get("prs") or [] if u != pr):
                    lab = "in-review"
                    notes.append("The ticket has another open PR to review.")
            r["links"] = {k: v for k, v in r["links"].items() if v}
        if r.get("design"):
            extra["design"] = r["design"]
        if r.get("blocked_by"):
            extra["blocked_by"] = [str(x) for x in r["blocked_by"]]
        if r.get("verdict"):
            extra["verdict"] = r["verdict"]
            pr = r["links"]["pr"]
            if pr.startswith("https://"):
                githost.for_url(pr).comment(
                    pr, f"**Factory verdict:** {r['verdict']['value']} on `{r['verdict']['sha'][:7]}` "
                                    f"(run `{self.run}`)\n" + markers.fmt(
                                        "verdict", value=r["verdict"]["value"], sha=r["verdict"]["sha"],
                                        risk=r["verdict"].get("merge_risk"), run=self.run))
        created = []
        gen = self.generation(ticket) + 1
        for c in r.get("create_tickets") or []:
            status = c.get("status", "none") if self.step == "L2" and c.get("status") in ("triage",) else "none"
            body = (c.get("body") or "") + f"\n\nCreated by {self.step} {self.sdef['name']} from {self.tracker.ref(tid)}.\n"
            nid, fresh = self.tracker.create(c["title"], body, status, c.get("fingerprint"), origin=tid,
                                             step=self.step, generation=gen, extra_labels=[f"from:{self.step}"])
            created.append({"id": nid, "created": fresh})
        if notes:
            summary = (summary + "\n\n" + " ".join(notes)).strip()
        summary = with_mirror_log(self.tracker, summary)
        repo = (r.get("repo") if self.step == "L2" else None) or (info or {}).get("repo") or self.repo_of(ticket) \
            if (self.sdef.get("needs_repo") or self.step == "L2") else None
        model = f"tier:{info['tier']}" if info and info.get("tier") else (info or {}).get("model")
        extra.update(self.run_facts(info))
        text, data = report.build(self.step, self.run, self.mode, r.get("outcome", "handed-on"), label_before, lab,
                                  summary, agent=self.agent if info else None, model=model,
                                  links=r.get("links"), created=created,
                                  duration_s=int(time.time() - self.started), repo=repo, extra=extra,
                                  details=disclosed(r["comment"]) if r.get("comment") else None,
                                  size=r.get("size") if self.step == "L2" else None)
        self.tracker.comment(tid, text + "".join(m + "\n" for m in marks))   # one comment per run: the report carries the agent's text
        self.tracker.drop_claims(tid, self.run)
        if lab in ("done", "wontfix"):
            self.tracker.close(tid, lab)
        else:
            self.tracker.set_status(tid, lab)
        summary = with_mirror_log(self.tracker, summary)   # the final swap mirrors after the report comment
        report.notify(self.product, tid, ticket.get("title", ""), data, summary)
        self._runlog(tid, r.get("outcome", "handed-on"), lab, model=model, repo=repo)
        self._cleanup(info)
        return {"outcome": r.get("outcome", "handed-on"), "ticket": tid, "label": lab, "run": self.run,
                "created": created, "summary": (r.get("summary") or "").strip().split("\n")[0]}

    def _needs_review(self, url):
        i = githost.for_url(url).pr_info(url)
        v = self.verdict(i)
        return i["state"] == "OPEN" and not (v and v.get("value") == "approve" and v.get("sha") == i["head"])

    def fail(self, ticket, reason, info=None, outcome="failed"):
        tid = ticket["id"]
        self.started = min(self.started, (info or {}).get("started") or self.started)
        n = self.attempts(self.tracker.get(tid)) + 1
        inp = self.sdef["input"][self.sdef["working"].index(ticket["status"])] \
            if ticket.get("status") in self.sdef["working"] else self.sdef["input"][0]
        if n >= self.max_attempts():
            r = self.hand_on(ticket, {"outcome": "to-human", "label": "needs-human",
                                      "summary": f"{self.step} failed {n} time(s), the limit; last error: {reason}"},
                             inp, info)
            r["reason"] = reason
            return r
        facts = self.run_facts(info)
        self.tracker.release(tid, inp, self.step, self.run, reason, attempt=n, limit=self.max_attempts(), outcome=outcome,
                             model_name=facts.get("model_name"),
                             cost_usd=(facts.get("usage") or {}).get("cost_usd"))
        _, data = report.build(self.step, self.run, self.mode, outcome, None, inp, reason, agent=self.agent,
                               model=f"tier:{info['tier']}" if info and info.get("tier") else None, extra=facts)
        report.notify(self.product, tid, ticket.get("title", ""), data, reason)
        self._runlog(tid, outcome, inp, exit_code=1)
        self._cleanup(info)
        return {"outcome": outcome, "ticket": tid, "label": inp, "reason": reason, "attempt": n}

    def _cleanup(self, info):
        if info and os.environ.get("FACTORY_KEEP_WORK") != "1":
            if info.get("repo_dir"):
                workdir.remove(info["repo_dir"], os.path.join(os.path.dirname(info["result_dir"]), "tree"))
            shutil.rmtree(os.path.dirname(info["result_dir"]), ignore_errors=True)

    # ------------------------------------------------------------ script steps
    def script_L1(self, ticket):
        """Intake: drop duplicates (same fingerprint, or same title as an older open ticket)."""
        fps = [m["value"] for m in markers.parse(ticket.get("body", "")) if m.kind == "fingerprint"]
        for fp in fps:
            older = [t for t in self.tracker.find(fp) if t["id"] != ticket["id"] and _older(t, ticket)]
            if older:
                return {"label": "wontfix", "outcome": "handed-on", "links": {"duplicate_of": self.tracker.ref(older[0]['id'])},
                        "summary": f"Duplicate of {self.tracker.ref(older[0]['id'])} (same fingerprint)."}
        norm = _norm_title(ticket.get("title", ""))
        for t in self.tracker.list_all():
            if t["id"] != ticket["id"] and _norm_title(t.get("title", "")) == norm and _older(t, ticket) \
                    and t.get("status") not in ("intake", "done", "wontfix"):
                return {"label": "wontfix", "outcome": "handed-on", "links": {"duplicate_of": self.tracker.ref(t['id'])},
                        "summary": f"Duplicate of {self.tracker.ref(t['id'])} (same title)."}
        return {"label": "triage", "outcome": "handed-on", "summary": "New ticket queued for triage."}

    def pr_route(self, info):
        """Where an approved PR goes when it isn't ready to merge, or None when it is. Used by L8 in both
        modes, and by the supervisor for PRs that wait on a person."""
        if info["state"] == "MERGED":
            return {"label": "merged", "outcome": "handed-on", "summary": "Already merged."}
        if info["state"] == "CLOSED":
            return {"label": "needs-human", "outcome": "to-human", "summary": "The PR was closed without merging."}
        red = githost.checks_red(info)
        why = f"The PR conflicts with `{info['base']}`: merge that branch into it and resolve." \
            if info["mergeable"] == "CONFLICTING" else f"Checks failed on the PR: {', '.join(red[:5])}." if red else None
        if why:
            hits = self.protected_hits(info)
            if hits:
                return {"label": "needs-human", "outcome": "to-human", "summary":
                        f"{why} It touches paths agents may not edit ({', '.join(hits[:3])}), so this is a person's."}
            return {"label": "changes-requested", "outcome": "handed-on", "summary": why}
        v = self.verdict(info)
        if v and v.get("sha") != info["head"]:
            return {"label": "in-review", "outcome": "handed-on",
                    "summary": f"The PR changed since L5's verdict on `{str(v.get('sha'))[:7]}`; its head is "
                               f"`{str(info['head'])[:7]}`."}
        return None

    def prs_route(self, prs):
        """`pr_route` for a ticket with one or more PRs: the first that isn't ready decides, and the ticket is
        `merged` when all are. Returns (result or None, [(url, info)] still open)."""
        infos = [(u, githost.for_url(u).pr_info(u)) for u in prs if u.startswith("https://")]
        if len(infos) > 1:      # a closed PR beside live ones was replaced, not refused
            infos = [x for x in infos if x[1]["state"] != "CLOSED"] or infos
        open_ = [(u, i) for u, i in infos if i["state"] != "MERGED"]
        if infos and not open_:
            return dict(self.pr_route(infos[-1][1]), links={"pr": infos[-1][0]}), []
        for u, i in open_:
            r = self.pr_route(i)
            if r:
                return dict(r, links={"pr": u}), open_
        return None, open_

    def human_L8(self, ticket):
        """Merge is a person's: hand over only a PR they can merge as it is."""
        wait = {"label": self.sdef["on_human"], "outcome": "to-human",
                "summary": f"The product's policy says a person does {self.step} {self.sdef['name']}."}
        pr = self.pr_of(ticket)
        if not pr or not pr.startswith("https://"):
            return wait
        r, open_ = self.prs_route(self.prs_of(ticket))
        if r:
            return r
        for u, info in open_:
            if info["draft"] and self.factory_readies(ticket):
                githost.for_url(u).mark_ready(u)
        if any(i["checks"] and not githost.checks_green(i) for _, i in open_):
            wait["summary"] += " Checks are still running."
        return dict(wait, links={"pr": pr})

    def script_L8(self, ticket):
        """Merge under the factory policy only when every BR-8 condition holds."""
        pr = self.pr_of(ticket)
        why = []
        if not pr:
            return {"label": "needs-human", "outcome": "to-human", "summary": "No PR is recorded for this ticket."}
        r, open_ = self.prs_route(self.prs_of(ticket))
        if r:
            return r
        if len(open_) > 1:
            return {"label": "awaiting-merge", "outcome": "to-human", "links": {"pr": pr},
                    "summary": "A person must merge: the ticket has more than one open PR."}
        pr, info = open_[0] if open_ else (pr, githost.for_url(pr).pr_info(pr))
        if not os.environ.get("FACTORY_SIGNING_KEY"):
            why.append("no signing key, so the factory verdict can't be trusted")
        verdicts = [(c, m) for c in info["comments"] for m in markers.parse(c["body"])
                    if m.kind == "verdict" and m.trusted()]
        v, v_at = (verdicts[-1][1], verdicts[-1][0]["at"]) if verdicts else (None, None)
        bot = verdicts[-1][0]["author"] if verdicts else None   # the factory's own identity
        if not v or v.get("value") != "approve" or v.get("sha") != info["head"]:
            why.append("no approving L5 verdict on the current head commit")
        elif v.get("risk") != "two-way":
            why.append("the change is a one-way door")
        if not githost.checks_green(info):
            why.append("required checks are not all green")
        size = self.tracker.size(ticket)
        if size not in self.ws.policy.eligible_sizes:
            why.append(f"size {size} is not eligible")
        repo = self.repo_of(ticket)
        hits = [f for f in info["files"] if config.glob_match(f, self.ws.protected_globs(repo))]
        if hits:
            why.append(f"touches protected paths ({', '.join(hits[:3])})")
        for rv in info["reviews"]:
            if rv["state"] == "CHANGES_REQUESTED" and (not v_at or not rv["at"] or rv["at"] > v_at):
                # a review with no time (GitLab's) may be newer than the verdict: it blocks (fail closed)
                why.append(f"{rv['author']} requested changes")
        # BR-8: no human comment unresolved. Review threads have a resolved state; PR comments
        # don't, so a person's comment after the verdict counts as open until L5 reviews again.
        try:
            open_threads = [t for t in githost.for_url(pr).unresolved_threads(pr) if t["author"] != bot]
            if open_threads:
                who = sorted({t["author"] for t in open_threads})
                why.append(f"{len(open_threads)} unresolved review thread(s) from {', '.join(who)}")
        except githost.GitHostError as e:
            why.append(f"review threads could not be read ({e})")
        # by marker, not by author: in local mode a person and the factory can share an account
        later = [c for c in info["comments"] if v_at and (c["at"] or "") > v_at and not markers.parse(c["body"])]
        if later:
            why.append(f"{', '.join(sorted({c['author'] for c in later}))} commented after the verdict")
        if why:
            return {"label": "awaiting-merge", "outcome": "to-human", "links": {"pr": pr},
                    "summary": "A person must merge: " + "; ".join(why) + "."}
        if info["draft"]:
            githost.for_url(pr).mark_ready(pr)
        githost.for_url(pr).merge(pr, info["head"])
        return {"label": "merged", "outcome": "handed-on", "links": {"pr": pr},
                "summary": f"Merged {pr} at `{info['head'][:7]}` under the product's factory merge policy."}

    def script_L9(self, ticket):
        repo = self.repo_of(ticket)
        r = self.ws.repo(repo or "") or {}
        cmd = (r.get("commands") or {}).get("e2e") or (r.get("commands") or {}).get("test")
        if not cmd:
            return {"label": "ready-to-deploy", "outcome": "handed-on",
                    "summary": f"Repo {repo} defines no e2e or test command; nothing to run."}
        src, base = self.ws.repo_dir(repo), self.base_of(ticket, repo)
        sha = workdir.resolve(src, base)
        at = f"{base}@{sha[:7]}"
        for pr in self.prs_of(ticket) or self.find_prs(ticket):
            merged = githost.for_url(pr).pr_info(pr)["merge_commit"] if pr.startswith("https://") else None
            if merged and subprocess.run(["git", "-C", src, "merge-base", "--is-ancestor", merged, sha],
                                         capture_output=True).returncode != 0:
                raise StepError(f"{at} does not contain {merged[:7]}, the merge of {pr}")
        tree = os.path.join(work_root(), self.product, self.run, "tests")
        try:
            os.makedirs(os.path.dirname(tree), exist_ok=True)
            ok, out = _sh(cmd, workdir.add(src, tree, sha), self.sdef["timeout_min"] * 60)
        finally:
            workdir.remove(src, tree)
            shutil.rmtree(os.path.dirname(tree), ignore_errors=True)
        if ok:
            return {"label": "ready-to-deploy", "outcome": "handed-on", "summary": f"`{cmd}` passed in {repo} at {at}."}
        res = {"label": "test-failed", "outcome": "handed-on",
               "summary": f"`{cmd}` failed in {repo} at {at}; a failure ticket was filed.",
               "create_tickets": [{"title": f"Automated tests fail in {repo} after {self.tracker.ref(ticket['id'])}",
                                   "body": f"`{cmd}` failed after {self.tracker.ref(ticket['id'])} merged.\n\n```\n{out[-3000:]}\n```",
                                   "fingerprint": f"repo:{repo}|test:{cmd}"}]}
        return self._diagnose(ticket, res, out)

    def _diagnose(self, ticket, res, output):
        """Optional agent pass that writes better failure tickets (agent_on_failure)."""
        if not (self.sdef.get("agent_on_failure") and self.agent):
            return res
        info = self.prepare(ticket)
        with open(os.path.join(info["result_dir"], "failure.log"), "w") as f:
            f.write(output[-20000:])
        cmd = [os.path.join(config.FACTORY, "bin", "factory-run"), "--agent", self.agent, "--step", self.step,
               "--ticket", ticket["id"], "--run", self.run, "--tier", info["tier"] or "small", self.product
               + ("/" + info["repo"] if info["repo"] else "")]
        env = {k: v for k, v in os.environ.items() if k not in SCRUB}
        env.update(FACTORY_RESULT_DIR=info["result_dir"], FACTORY_WORKER="1")
        subprocess.run(cmd, env=env)
        try:
            ag = json.load(open(os.path.join(info["result_dir"], "result.json")))
            tickets = [c for c in ag.get("create_tickets") or [] if c.get("title") and c.get("fingerprint")]
            for c in tickets:
                if c.get("body_file"):
                    p = os.path.realpath(os.path.join(info["result_dir"], c["body_file"]))
                    if p.startswith(os.path.realpath(info["result_dir"]) + os.sep):
                        c["body"] = open(p).read()
            if tickets:
                res["create_tickets"] = tickets
            if ag.get("summary"):
                res["summary"] = res["summary"] + "\n\n" + ag["summary"]
        except (OSError, ValueError):
            pass
        self._cleanup(info)
        return res

    # ------------------------------------------------------------ L10 batch
    def batch_pass(self, mode):
        deploy_cfg = self.ws.deploy_cfg
        out = {"outcome": "nothing-to-do", "deployed": [], "verified": [], "failed": [], "to_human": []}
        batch = self._claim_all("ready-to-deploy", "deploying")
        if batch:
            if mode == "human" or not deploy_cfg.get("command") or not deploy_cfg.get("verify"):
                why = "the product's policy says a person deploys" if mode == "human" else \
                    "the product defines no deploy and verify commands"
                for t in batch:
                    self.hand_on(t, {"label": "awaiting-deploy", "outcome": "to-human",
                                     "summary": f"Waiting for a person to deploy: {why}. Set `deployed` "
                                                f"when it's out; the factory then verifies it."}, "ready-to-deploy")
                    out["to_human"].append(t["id"])
            else:
                bid = "b-" + secrets.token_hex(3)
                ok, log = _sh(deploy_cfg["command"], self.ws.path, self.sdef["timeout_min"] * 60)
                ids = ",".join(t["id"] for t in batch)
                for t in batch:
                    if ok:
                        self.hand_on(t, {"label": "deployed", "outcome": "handed-on",
                                         "summary": f"Deployed in batch `{bid}` with "
                                                    f"{', '.join(self.tracker.ref(x['id']) for x in batch)}."},
                                     "ready-to-deploy", marks=[markers.fmt("batch", id=bid, tickets=ids)])
                        out["deployed"].append(t["id"])
                    else:
                        out["failed"].append(t["id"])
                if not ok:
                    self._incident(batch, "ready-to-deploy", "deploy", log)
        ver = self._claim_all("deployed", "verifying")
        if ver:
            cmd = deploy_cfg.get("verify")
            if not cmd:
                for t in ver:
                    self.hand_on(t, {"label": "needs-human", "outcome": "to-human",
                                     "summary": "The product defines no verify command, so the deploy can't be "
                                                "verified."}, "deployed")
                    out["to_human"].append(t["id"])
            else:
                ok, log = _sh(cmd, self.ws.path, self.sdef["timeout_min"] * 60)
                if ok:
                    for t in ver:
                        self.hand_on(t, {"label": "done", "outcome": "handed-on",
                                         "summary": f"Verified with `{cmd}`."}, "deployed")
                        out["verified"].append(t["id"])
                else:
                    rb = deploy_cfg.get("rollback")
                    if rb:
                        rok, rlog = _sh(rb, self.ws.path, self.sdef["timeout_min"] * 60)
                        log += f"\n\nrollback `{rb}`: {'ok' if rok else 'FAILED'}\n{rlog[-2000:]}"
                    self._incident(ver, "deployed", "verify", log)
                    out["failed"] += [t["id"] for t in ver]
        if batch or ver:
            out["outcome"] = "handed-on" if not out["failed"] else "failed"
        else:
            self._runlog(None, "nothing-to-do", claim="none")
        return out

    def _claim_all(self, inp, wk):
        won = []
        for t in self.tracker.list(inp, limit=200):
            if self.tracker.claim(t["id"], inp, wk, self.step, self.run):
                won.append(self.tracker.get(t["id"]))
        return won

    def _incident(self, tickets, label_before, phase, log):
        ids = ", ".join(self.tracker.ref(t["id"]) for t in tickets)
        res = {"label": "deploy-failed", "outcome": "handed-on",
               "summary": f"The {phase} failed for {ids}; an incident ticket was filed.",
               "create_tickets": [{"title": f"{self.product}: {phase} failed for {ids}",
                                   "body": f"The {phase} command failed.\n\n```\n{log[-3000:]}\n```",
                                   "fingerprint": f"product:{self.product}|check:{phase}"}]}
        res = self._diagnose(tickets[0], res, log)
        first = True
        for t in tickets:
            r = dict(res)
            if not first:
                r["create_tickets"] = []
            self.hand_on(t, r, label_before)
            first = False


def _sh(cmd, cwd, timeout):
    try:
        p = subprocess.run(["bash", "-c", cmd], cwd=cwd, capture_output=True, text=True, timeout=timeout)
        return p.returncode == 0, (p.stdout or "") + (p.stderr or "")
    except subprocess.TimeoutExpired:
        return False, f"timed out after {timeout}s"


def _older(a, b):
    return (a.get("created_at") or "", _n(a["id"])) < (b.get("created_at") or "", _n(b["id"]))


def _n(x):
    try:
        return int(x)
    except ValueError:
        return 0


def _norm_title(t):
    return re.sub(r"[^a-z0-9]+", " ", t.lower()).strip()


def _factory_version():
    r = subprocess.run(["git", "-C", config.FACTORY, "describe", "--tags", "--always"], capture_output=True, text=True)
    return r.stdout.strip() or "unknown"
