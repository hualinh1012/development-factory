#!/usr/bin/env bash
# A fake `gh` for the GitHub tracker. Usage: fake_gh_issues <bindir>   (needs $T, the test's temp dir)
# Every call appends its argv to $T/gh.log. Issues live in $T/gh/issues.json, a list of
# {"number", "title", "labels": [names], "state": "OPEN"|"CLOSED", "updatedAt"}; `issue edit`, `issue close`
# and comments change it. `--label` and `--state` filter `issue list`; `--search` is only logged.
# Projects: `project view` answers {"id": "PVT_1"}, `project field-list` answers $T/gh/fields.json,
# `project item-list` $T/gh/items.json (default no items), `project item-add` {"id": "PVTI_new"}.
# A file $T/gh/fail_<subcommand> (e.g. fail_item-edit) makes that subcommand exit 1 with "boom".
fake_gh_issues() {
  local bindir="$1"
  mkdir -p "$bindir" "$T/gh"
  [[ -f "$T/gh/issues.json" ]] || echo '[]' > "$T/gh/issues.json"
  cat > "$bindir/gh" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$T/gh.log"
exec python3 -I "$T/gh/fake.py" "$T/gh" "\$@"
SH
  chmod +x "$bindir/gh"
  cat > "$T/gh/fake.py" <<'PY'
import json, os, sys
d, args = sys.argv[1], sys.argv[2:]
sub = args[1] if len(args) > 1 else ""
if os.path.exists(os.path.join(d, "fail_" + sub)):
    print("boom", file=sys.stderr); sys.exit(1)
p = os.path.join(d, "issues.json")
issues = json.load(open(p))

def opt(name):
    return args[args.index(name) + 1] if name in args else None

def out(i):
    return {"number": i["number"], "title": i.get("title", ""), "labels": [{"name": n} for n in i.get("labels", [])],
            "state": i.get("state", "OPEN"), "createdAt": i.get("createdAt", "2020-01-01T00:00:00Z"),
            "updatedAt": i.get("updatedAt", "2020-01-01T00:00:00Z"), "stateReason": i.get("stateReason"),
            "body": i.get("body", ""), "url": "https://github.com/o/r/issues/%d" % i["number"],
            "comments": i.get("comments", [])}

def find(n):
    return next(i for i in issues if str(i["number"]) == str(n))

def save():
    json.dump(issues, open(p, "w"))

def read(name, default):
    f = os.path.join(d, name)
    return open(f).read() if os.path.exists(f) else default

if args[0] == "issue" and sub == "list":
    st, lb = opt("--state"), opt("--label")
    print(json.dumps([out(i) for i in issues if i.get("state", "OPEN").lower() == st and (lb is None or lb in i.get("labels", []))]))
elif args[0] == "issue" and sub == "view":
    print(json.dumps(out(find(args[2]))))
elif args[0] == "issue" and sub == "edit":
    i = find(args[2])
    if "--add-label" in args and opt("--add-label") not in i.setdefault("labels", []):
        i["labels"].append(opt("--add-label"))
    if "--remove-label" in args:
        i["labels"] = [x for x in i.get("labels", []) if x != opt("--remove-label")]
    save()
elif args[0] == "issue" and sub == "close":
    find(args[2])["state"] = "CLOSED"; save()
elif args[0] == "label" and sub == "list":
    print("[]")
elif args[0] == "api" and "POST" in args:
    n = int(args[3].split("/")[-2])
    body = json.loads(sys.stdin.read())["body"]
    i = find(n); cid = 1000 + len(i.setdefault("comments", []))
    i["comments"].append({"body": body, "url": "https://github.com/o/r/issues/%d#issuecomment-%d" % (n, cid),
                          "author": {"login": "factory"}, "createdAt": "2020-01-01T00:00:00Z"})
    save(); print(json.dumps({"id": cid}))
elif args[0] == "project" and sub == "view":
    print('{"id": "PVT_1"}')
elif args[0] == "project" and sub == "field-list":
    print(read("fields.json", '{"fields": []}'))
elif args[0] == "project" and sub == "item-list":
    print(read("items.json", '{"items": []}'))
elif args[0] == "project" and sub == "item-add":
    print('{"id": "PVTI_new"}')
PY
}

# gh_workspace <dir>: a v2 workspace whose tracker is GitHub (o/r), with issue 1 open and unlabelled.
gh_workspace() {
  make_v2_workspace "$1" '[{"name":"api","url":"https://github.com/o/r.git","branch":"main"}]'
  yq -i '.tracker = {"type": "github", "repo": "o/r"}' "$1/.factory/repos.yaml"
  echo '[{"number": 1, "title": "one", "labels": []}]' > "$T/gh/issues.json"
}
