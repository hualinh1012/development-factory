#!/usr/bin/env bash
# The Jira Cloud tracker (REST v2) against tests/helpers/fake_jira.py.

_jira() {  # a Jira-tracker workspace in $D (project EX) and a fake Jira on a free port; J runs its adapter
  T="$(mktmp)"; D="$T/products/p"; JD="$T/jira"
  export FACTORY_PRODUCTS_DIR="$T/products" FACTORY_RUNS_DIR="$T/runs" FACTORY_WORK_DIR="$T/work"
  export FACTORY_JIRA_EMAIL=bot@example.com FACTORY_JIRA_API_TOKEN=tok
  unset FACTORY_SIGNING_KEY FACTORY_DASHBOARD_URL
  mkdir -p "$JD"
  make_v2_workspace "$D" '[{"name":"api","url":"https://github.com/o/r.git","branch":"main"}]'
  local port
  port="$(python3 -I -c "import socket; s=socket.socket(); s.bind(('127.0.0.1',0)); print(s.getsockname()[1])")"
  P="$port" yq -i '.tracker = {"type": "jira", "site": "http://127.0.0.1:" + strenv(P), "project": "EX"}' \
    "$D/.factory/repos.yaml"
  cat > "$JD/issues.json" <<'JSON'
[{"key": "EX-1", "summary": "one", "labels": [], "status": "To Do", "category": "new",
  "created": "2020-01-01T00:00:00.000+0000", "comments": []},
 {"key": "EX-2", "summary": "two", "labels": ["designing"], "status": "To Do", "category": "new",
  "created": "2020-01-02T00:00:00.000+0000", "comments": []}]
JSON
  python3 -I "$FACTORY_ROOT/tests/helpers/fake_jira.py" "$port" "$JD" >/dev/null 2>&1 &
  JPID=$!
  trap 'rc=$?; kill '"$JPID"' 2>/dev/null; cleanup_tmp; exit $rc' EXIT
  local i
  for i in $(seq 1 50); do [[ -f "$JD/started" ]] && break; sleep 0.1; done
  J=("$FACTORY_ROOT/trackers/jira/adapter" --workspace "$D")
}

_jira_py() {  # _jira_py <code>: python with tr = the workspace's Jira tracker
  python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib'); from factory import config, trackers
tr = trackers.load(config.Workspace('$D'))
$1"
}

_jset() {  # _jset <jq filter>: change the fake's issues
  jq "$1" "$JD/issues.json" > "$JD/i.tmp" && mv "$JD/i.tmp" "$JD/issues.json"
}

_transitions() {  # Validation (id 31) and Done (id 41) are offered on every issue
  echo '[{"id": "31", "name": "Send to validation", "to": "Validation"},
         {"id": "41", "name": "Finish", "to": "Done", "category": "done"}]' > "$JD/transitions.json"
}

test_jira_list_and_get() {
  _jira
  local out; out="$("${J[@]}" list --status designing)"
  assert_eq 1 "$(jq length <<<"$out")"
  assert_eq "EX-2 designing" "$(jq -r '.[0].id + " " + .[0].status' <<<"$out")"
  assert_eq "EX-1" "$("${J[@]}" list --status none | jq -r '.[0].id')"
  out="$("${J[@]}" get EX-2)"
  assert_eq "EX-2 two designing open 2020-01-02T00:00:00Z" \
    "$(jq -r '[.id, .title, .status, .state, .created_at] | join(" ")' <<<"$out")"
  assert_contains "$(jq -r .url <<<"$out")" "/browse/EX-2"
  assert_contains "$(cat "$JD/requests.log")" "POST /rest/api/2/search/jql"
  # a Done ticket is closed
  _jset '(.[] | select(.key == "EX-2")).category = "done"'
  assert_eq closed "$("${J[@]}" get EX-2 | jq -r .state)"
}

test_jira_reads_a_subtasks_parent() {
  _jira
  _jset '(.[] | select(.key == "EX-2")).parent = "EX-1"'
  assert_eq EX-1 "$("${J[@]}" get EX-2 | jq -r .parent)"
  assert_eq EX-1 "$("${J[@]}" list --status designing | jq -r '.[0].parent')"
  assert_eq null "$("${J[@]}" get EX-1 | jq -r .parent)"
}

test_jira_claim_race() {
  _jira
  local i pids=()
  for i in 1 2; do
    ( "${J[@]}" claim EX-1 --from none --to triaging --step L1 --run "r-$i" > "$T/claim-$i" 2>/dev/null || true ) &
    pids+=($!)
  done
  wait "${pids[@]}"   # not a bare wait: the fake server is a child too
  assert_eq 1 "$(cat "$T/claim-1" "$T/claim-2" | jq -s '[.[] | select(.won)] | length')"
  local t; t="$("${J[@]}" get EX-1)"
  assert_eq triaging "$(jq -r .status <<<"$t")"
  assert_eq 1 "$(jq '[.comments[] | select(.body | test("factory:claim"))] | length' <<<"$t")"
}

test_jira_marker_roundtrip_signed() {
  _jira
  export FACTORY_SIGNING_KEY=k
  "${J[@]}" set-status EX-1 triaging >/dev/null
  "${J[@]}" release EX-1 --to triage --step L1 --run r-1 --reason "it broke" >/dev/null
  assert_eq "True triage" "$(_jira_py "
from factory import markers
t = tr.get('EX-1')
m = markers.in_comments(t['comments'], 'release')
print(m[-1].trusted(), m[-1]['to'])")"
}

test_jira_markers_live_in_a_comment_property() {
  _jira
  export FACTORY_SIGNING_KEY=k
  # Markdown becomes wiki markup; markers leave the body for the hidden `factory` property
  local out; out="$(_jira_py "
from factory import markers
tr.comment('EX-1', '**hello** \x60x\x60\n' + markers.fmt('release', step='L1', run='r-1', to='triage'))
c = tr.get('EX-1')['comments'][-1]
print(c['body'].splitlines()[0], markers.parse(c['body'])[0].trusted())")"
  assert_eq "*hello* {{x}} True" "$out"
  local stored; stored="$(jq -c '.[0].comments[-1]' "$JD/issues.json")"
  assert_eq '*hello* {{x}}' "$(jq -r .body <<<"$stored")"
  assert_contains "$(jq -r '.properties[0].value.markers[0]' <<<"$stored")" '<!-- factory:release'
  # a markers-only comment still gets a body (Jira refuses an empty one)
  _jira_py "from factory import markers; tr.comment('EX-1', markers.fmt('batch', id='b-1', tickets='EX-1'))" >/dev/null
  assert_eq '_(factory bookkeeping)_' "$(jq -r '.[0].comments[-1].body' "$JD/issues.json")"
}

test_jira_reads_markers_written_in_the_body() {
  _jira
  export FACTORY_SIGNING_KEY=k
  # comments from before the property: markers in the body, some inside {noformat}
  local m; m="$(_jira_py "from factory import markers; print(markers.fmt('release', step='L1', run='r-1', to='triage'))")"
  jq --arg m "$m" '.[0].comments = [{"id":"1","body":("hello\n{noformat}\n" + $m + "\n{noformat}")},
                                    {"id":"2","body":("plain " + $m)}]' "$JD/issues.json" > "$T/i" && mv "$T/i" "$JD/issues.json"
  assert_eq "0 True True" "$(_jira_py "
from factory import markers
cs = tr.get('EX-1')['comments']
print(cs[0]['body'].count('noformat'), *[markers.parse(c['body'])[0].trusted() for c in cs])")"
}

test_jira_intake_anded() {
  _jira
  yq -i '.tracker.intake = "sprint in openSprints()"' "$D/.factory/repos.yaml"
  echo '{"sprint in openSprints()": ["EX-1"]}' > "$JD/intake.json"
  assert_eq "EX-1" "$("${J[@]}" list --status none | jq -r 'map(.id) | join(",")')"
  local log; log="$(grep 'POST /rest/api/2/search/jql' "$JD/requests.log")"
  assert_contains "$log" 'AND (sprint in openSprints())'
  assert_contains "$log" 'project = EX'
  : > "$JD/requests.log"
  "${J[@]}" list --status designing >/dev/null
  assert_not_contains "$(cat "$JD/requests.log")" "openSprints"
}

test_jira_mirror_transition() {
  _jira; _transitions
  sed_i 's/^| `in-review` | `in-review` | *|/| `in-review` | `in-review` | Validation |/' "$D/.factory/labels.md"
  "${J[@]}" set-status EX-1 in-review >/dev/null
  assert_contains "$(grep 'POST /rest/api/2/issue/EX-1/transitions' "$JD/requests.log")" '"id": "31"'
  assert_eq "in-review Validation" "$(jq -r '.[0].labels[0] + " " + .[0].status' "$JD/issues.json")"
  # already there: no second transition
  "${J[@]}" set-status EX-1 in-review >/dev/null
  assert_eq 1 "$(grep -c 'POST /rest/api/2/issue/EX-1/transitions' "$JD/requests.log")"
}

test_jira_mirror_missing_transition() {
  _jira
  sed_i 's/^| `in-review` | `in-review` | *|/| `in-review` | `in-review` | Validation |/' "$D/.factory/labels.md"
  local err; err="$("${J[@]}" set-status EX-1 in-review 2>&1 >/dev/null)"
  assert_exit 0 "${J[@]}" set-status EX-1 in-review
  assert_contains "$err" "EX-1"
  assert_contains "$err" "Validation"
  assert_eq in-review "$("${J[@]}" get EX-1 | jq -r .status)"
  assert_contains "$(_jira_py "tr.set_status('EX-1', 'in-review'); print(tr.mirror_log)")" "Validation"
}

test_jira_close() {
  _jira; _transitions
  yq -i '.tracker.close = {"done": "Done"}' "$D/.factory/repos.yaml"
  "${J[@]}" close EX-1 --status done >/dev/null
  assert_contains "$(grep 'POST /rest/api/2/issue/EX-1/transitions' "$JD/requests.log")" '"id": "41"'
  assert_eq closed "$("${J[@]}" get EX-1 | jq -r .state)"
  # no transition named for wontfix: labelled, left open, said so
  local err; err="$("${J[@]}" close EX-2 --status wontfix 2>&1 >/dev/null)"
  assert_contains "$err" "wontfix"
  assert_eq "wontfix open" "$("${J[@]}" get EX-2 | jq -r '.status + " " + .state')"
}

test_jira_close_off() {
  _jira; _transitions
  yq -i '.tracker.close = {}' "$D/.factory/repos.yaml"
  "${J[@]}" close EX-1 --status done >/dev/null
  assert_not_contains "$(cat "$JD/requests.log")" "POST /rest/api/2/issue/EX-1/transitions"
  assert_eq "done open" "$("${J[@]}" get EX-1 | jq -r '.status + " " + .state')"
}

test_jira_close_unset_person_closes() {
  _jira; _transitions
  assert_eq False "$(_jira_py "print(tr.closes)")"
  "${J[@]}" close EX-1 --status done >/dev/null
  assert_not_contains "$(cat "$JD/requests.log")" "/transitions"
  assert_eq "done open" "$("${J[@]}" get EX-1 | jq -r '.status + " " + .state')"
  # an open `done` ticket is the normal case, not a reopened one
  "$FACTORY_ROOT/bin/factory-supervise" p >/dev/null
  assert_eq done "$("${J[@]}" get EX-1 | jq -r .status)"
  # with close naming transitions, the same open ticket counts as reopened
  yq -i '.tracker.close = {"done": "Done"}' "$D/.factory/repos.yaml"
  assert_eq True "$(_jira_py "print(tr.closes)")"
  "$FACTORY_ROOT/bin/factory-supervise" p >/dev/null
  assert_eq triage "$("${J[@]}" get EX-1 | jq -r .status)"
}

test_jira_create_find_and_closed() {
  _jira
  printf 'body\n' > "$T/b"
  local out; out="$("${J[@]}" create --title "New" --body-file "$T/b" --status triage --fingerprint abc)"
  assert_eq "EX-3 true" "$(jq -r '.id + " " + (.created | tostring)' <<<"$out")"
  assert_eq "Task needs-triage" "$(jq -r '.[2].issuetype + " " + .[2].labels[0]' "$JD/issues.json")"
  assert_exit 4 "${J[@]}" create --title "Again" --body-file "$T/b" --fingerprint abc
  assert_eq "EX-3" "$("${J[@]}" find --fingerprint abc | jq -r '.[0].id')"
  assert_contains "$(grep 'text ~' "$JD/requests.log" | head -1)" 'text ~ \"\\\"fp-'
  yq -i '.tracker.issue_type = "Story"' "$D/.factory/repos.yaml"
  "${J[@]}" create --title "S" --body-file "$T/b" >/dev/null
  assert_eq Story "$(jq -r '.[3].issuetype' "$JD/issues.json")"
  _jset '.[0].category = "done" | .[0].resolution = "Won'"'"'t Do" | .[1].category = "done" | .[1].resolution = "Done"'
  assert_eq "EX-1:not_planned,EX-2:completed" \
    "$(_jira_py "print(','.join(sorted(t['id'] + ':' + t['close_reason'] for t in tr.list_closed())))")"
}

test_jira_paging_and_retry() {
  _jira
  python3 -I -c "
import json
json.dump([{'key': 'EX-%d' % n, 'summary': 's', 'labels': ['designing'], 'created': '2020-01-01T00:00:00.000+0000'}
           for n in range(1, 251)], open('$JD/issues.json', 'w'))"
  assert_eq 250 "$("${J[@]}" list --status designing --limit 1000 | jq length)"
  assert_eq 3 "$(grep -c 'POST /rest/api/2/search/jql' "$JD/requests.log")"
  assert_contains "$(cat "$JD/requests.log")" '"nextPageToken": "200"'
  assert_eq "1 30" "$(_jira_py "
import io, urllib.error
from factory.trackers import jira
calls, waits = [], []
jira.time.sleep = waits.append
real = jira.urllib.request.urlopen
def fake(req, timeout=None):
    calls.append(1)
    if len(calls) == 1:
        raise urllib.error.HTTPError(req.full_url, 429, 'slow', {'Retry-After': '99'}, io.BytesIO(b''))
    return real(req, timeout=timeout)
jira.urllib.request.urlopen = fake
tr._get('EX-1')
print(len(waits), waits[0])")"
}

test_jira_missing_creds() {
  _jira
  unset FACTORY_JIRA_API_TOKEN
  local err; err="$("${J[@]}" get EX-1 2>&1 >/dev/null || true)"
  assert_contains "$err" "set FACTORY_JIRA_EMAIL and FACTORY_JIRA_API_TOKEN"
}

test_jira_labels_with_space_refused() {
  _jira
  sed_i 's/^| `blocked` | `blocked` |/| `blocked` | `is blocked` |/' "$D/.factory/labels.md"
  local err; err="$("${J[@]}" ensure-labels 2>&1 >/dev/null || true)"
  assert_exit 1 "${J[@]}" ensure-labels
  assert_contains "$err" "is blocked"
  sed_i 's/`is blocked`/`blocked`/' "$D/.factory/labels.md"
  assert_exit 0 "${J[@]}" ensure-labels
}

test_jira_creds_scrubbed() {
  assert_eq "True True True" "$(python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib')
from factory import worker
print(*(n in worker.SCRUB for n in ('FACTORY_JIRA_EMAIL', 'FACTORY_JIRA_API_TOKEN', 'FACTORY_GITLAB_TOKEN')))")"
  assert_eq "glt -" "$(FACTORY_GITLAB_TOKEN=glt python3 -I -c "import os, sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib')
from factory import identity
identity.apply()
print(os.environ.get('GITLAB_TOKEN'), os.environ.get('FACTORY_GITLAB_TOKEN', '-'))")"
}

test_markdown_to_wiki() {
  local out; out="$(python3 -I -c "
import sys; sys.path.insert(0, '$FACTORY_ROOT/bin/lib')
from factory import wiki
print(wiki.convert('''#### Brief
**Why:** see \`a/{b}.js\` and [doc](https://x.y/a_b) [sic]
1. one
   - nested *it*
2. two
> quote

| a | b |
|---|---|
| 1 | 2 |
\`\`\`
**raw** {x}
\`\`\`
<!-- factory:note step=L2 -->'''))")"
  assert_eq 'h4. Brief
*Why:* see {{a/\{b\}.js}} and [doc|https://x.y/a_b] \[sic]
# one
#* nested _it_
# two
{quote}
quote
{quote}

||a||b||
|1|2|
{code}
**raw** {x}
{code}
<!-- factory:note step=L2 -->' "$out"
}
