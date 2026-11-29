"""Command-line face of a tracker adapter (C-app §8). JSON out; exit 0 ok, 3 claim lost,
4 refused (an open ticket has the same fingerprint), 1 error.

  adapter [--workspace DIR] list --status <s> [--limit n]     (s may be `none`)
  adapter get <id>
  adapter claim <id> --from <s> --to <s> --step <Lx> --run <id>
  adapter release <id> --to <s> --step <Lx> --run <id> --reason <text>
  adapter set-status <id> <s>
  adapter comment <id> --body-file <f>
  adapter create --title <t> --body-file <f> [--status <s>] [--origin <id>] [--step <Lx>]
                 [--generation <n>] [--fingerprint <f>]
  adapter find --fingerprint <f>
  adapter close <id> --status done|wontfix
  adapter ensure-labels
"""
import argparse
import json
import os
import sys

from . import config
from .trackers import base, load


def find_workspace(start):
    d = os.path.realpath(start)
    while True:
        if os.path.isfile(os.path.join(d, "repos.yaml")):
            return d
        if os.path.dirname(d) == d:
            return None
        d = os.path.dirname(d)


def main(expected_type=None, argv=None):
    p = argparse.ArgumentParser(prog="adapter", description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    p.add_argument("--workspace")
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("list"); s.add_argument("--status", required=True); s.add_argument("--limit", type=int, default=50)
    s = sub.add_parser("get"); s.add_argument("id")
    s = sub.add_parser("claim"); s.add_argument("id")
    for a in ("--from", "--to", "--step", "--run"):
        s.add_argument(a, required=True)
    s = sub.add_parser("release"); s.add_argument("id")
    for a in ("--to", "--step", "--run", "--reason"):
        s.add_argument(a, required=True)
    s = sub.add_parser("set-status"); s.add_argument("id"); s.add_argument("status")
    s = sub.add_parser("comment"); s.add_argument("id"); s.add_argument("--body-file", required=True)
    s = sub.add_parser("create")
    s.add_argument("--title", required=True); s.add_argument("--body-file", required=True)
    s.add_argument("--status", default="none"); s.add_argument("--origin"); s.add_argument("--step")
    s.add_argument("--generation"); s.add_argument("--fingerprint")
    s = sub.add_parser("find"); s.add_argument("--fingerprint", required=True)
    s = sub.add_parser("close"); s.add_argument("id"); s.add_argument("--status", required=True)
    sub.add_parser("ensure-labels")
    a = p.parse_args(argv)

    wsdir = a.workspace or os.environ.get("FACTORY_WORKSPACE") or find_workspace(os.getcwd())
    if not wsdir:
        print("no workspace: pass --workspace or run inside a product tree", file=sys.stderr)
        return 1
    try:
        ws = config.Workspace(wsdir)
        if expected_type and ws.tracker_cfg.get("type") != expected_type:
            print(f"workspace tracker is '{ws.tracker_cfg.get('type')}', not {expected_type}", file=sys.stderr)
            return 1
        tr = load(ws)
        statuses = set(config.all_statuses())
        for attr in ("status", "from", "to"):
            v = getattr(a, attr, None)
            if v is not None and v not in statuses:
                print(f"unknown status '{v}'", file=sys.stderr)
                return 1
        out, code = None, 0
        if a.cmd == "list":
            out = tr.list(a.status, a.limit)
        elif a.cmd == "get":
            out = tr.get(a.id)
        elif a.cmd == "claim":
            won = tr.claim(a.id, getattr(a, "from"), a.to, a.step, a.run)
            out, code = {"won": won}, 0 if won else base.LOST
        elif a.cmd == "release":
            tr.release(a.id, a.to, a.step, a.run, a.reason)
            out = {"ok": True}
        elif a.cmd == "set-status":
            tr.set_status(a.id, a.status)
            out = {"ok": True}
        elif a.cmd == "comment":
            out = {"comment": tr.comment(a.id, open(a.body_file).read())}
        elif a.cmd == "create":
            tid, created = tr.create(a.title, open(a.body_file).read(), a.status, a.fingerprint, a.origin,
                                     a.step, a.generation)
            out, code = {"id": tid, "created": created}, 0 if created else 4
        elif a.cmd == "find":
            out = [{"id": t["id"], "title": t["title"]} for t in tr.find(a.fingerprint)]
        elif a.cmd == "close":
            tr.close(a.id, a.status)
            out = {"ok": True}
        elif a.cmd == "ensure-labels":
            out = tr.ensure_labels()
        print(json.dumps(out, indent=1))
        return code
    except (config.ConfigError, base.TrackerError, OSError) as e:
        print(f"tracker: {e}", file=sys.stderr)
        return 1
