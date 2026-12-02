#!/usr/bin/env bash
# The git host seam (bin/lib/factory/githost/): one interface, a backend per host.

_py() { python3 -I -c "import sys; sys.path.insert(0,'$FACTORY_ROOT/bin/lib'); from factory import githost; $1"; }

test_for_url_picks_host() {
  assert_eq "github gitlab" "$(_py 'print(githost.for_url("https://github.com/o/r/pull/1").name, githost.for_url("https://gitlab.com/g/p/-/merge_requests/2").name)')"
  assert_eq "github" "$(_py 'print(githost.for_url("https://GitHub.com/o/r/pull/1").name)')"
}

test_for_url_other_https_host_is_github_and_non_url_raises() {
  assert_eq "github" "$(_py 'print(githost.for_url("https://ghe.example.com/o/r/pull/3").name)')"
  assert_contains "$(_py 'githost.for_url("x")' 2>&1 || true)" "GitHostError"
}

test_for_repo_uses_configured_host() {
  assert_eq "github gitlab" "$(_py 'print(githost.for_repo({"url":"https://github.com/o/r"}).name, githost.for_repo({"url":"https://x.example/o/r","host":"gitlab"}).name)')"
}

test_module_aliases_kept() {
  assert_eq "ok" "$(_py 'githost.linked_prs, githost.pr_info, githost.review_threads, githost.unresolved_threads, githost.checks_red, githost.checks_green, githost.comment, githost.mark_ready, githost.merge, githost.GOOD, githost.BAD; print("ok")')"
}

test_github_pr_ref() {
  assert_eq "refs/pull/7/head" "$(_py 'print(githost.GitHubHost().pr_ref(7))')"
}

test_github_parse_pr_url() {
  assert_eq "('o/r', 12) None" "$(_py 'h = githost.GitHubHost(); print(h.parse_pr_url("https://github.com/o/r/pull/12"), h.parse_pr_url("https://x/y"))')"
}

test_github_search_prs_matches_whole_ref() {
  local T; T="$(mktmp)"; mkdir "$T/bin"
  cat > "$T/bin/gh" <<SH
#!/usr/bin/env bash
echo "\$*" > "$T/gh.log"
echo '[{"url":"u1","title":"fix #7 thing","headRefName":"a"},{"url":"u2","title":"fix #70","headRefName":"b"},{"url":"u3","title":"x","headRefName":"feat/#7-y"}]'
SH
  chmod +x "$T/bin/gh"
  assert_eq "u1 u3" "$(PATH="$T/bin:$PATH" _py 'print(*githost.GitHubHost().search_prs("o/r", "#7"))')"
  assert_contains "$(cat "$T/gh.log")" "pr list -R o/r --search #7 --state all --json"
}

# --- GitLab, through tests/helpers/fake_glab.sh ---
source "${FACTORY_ROOT:-$(dirname "${BASH_SOURCE[0]}")/..}/tests/helpers/fake_glab.sh"

_gl_setup() {  # sets $T, puts the fake glab in $T/bin, writes a base fixture MR
  T="$(mktmp)"; fake_glab "$T/bin"
  cat > "$T/glab/mr_view.json" <<'J'
{"iid":5,"web_url":"https://gitlab.com/a/b/c/proj/-/merge_requests/5","state":"opened","draft":true,"sha":"abc",
 "target_branch":"main","source_branch":"ai/EX-5-x","detailed_merge_status":"mergeable","has_conflicts":false,
 "merge_commit_sha":null,"squash_commit_sha":null,"head_pipeline":{"id":9},"reviewers":[]}
J
}
_gl() { PATH="$T/bin:$PATH" _py "h = githost.GitLabHost(); U = 'https://gitlab.com/a/b/c/proj/-/merge_requests/5'; $1"; }

test_gitlab_parse_nested_group() {
  assert_eq "('a/b/c/proj', 5)" "$(_py 'print(githost.GitLabHost().parse_pr_url("https://gitlab.com/a/b/c/proj/-/merge_requests/5"))')"
  assert_eq "refs/merge-requests/5/head" "$(_py 'print(githost.GitLabHost().pr_ref(5))')"
}

test_gitlab_pr_info_shape() {
  _gl_setup
  assert_eq "number,url,state,draft,head,base,branch,mergeable,merge_commit,files,checks,reviews,comments OPEN True" \
    "$(_gl 'i = h.pr_info(U); print(",".join(i), i["state"], i["draft"])')"
}

test_gitlab_checks() {
  _gl_setup
  echo '[{"name":"a","status":"success"},{"name":"b","status":"failed","allow_failure":true},{"name":"c","status":"running"}]' > "$T/glab/jobs.json"
  assert_eq "False [] ['SUCCESS', 'NEUTRAL', 'PENDING']" "$(_gl 'i = h.pr_info(U); print(h.checks_green(i), h.checks_red(i), [c["state"] for c in i["checks"]])')"
  echo '[{"name":"a","status":"success"},{"name":"b","status":"skipped"},{"name":"c","status":"manual"}]' > "$T/glab/jobs.json"
  assert_eq "True" "$(_gl 'print(h.checks_green(h.pr_info(U)))')"
  echo '[{"name":"a","status":"failed"},{"name":"b","status":"canceled"}]' > "$T/glab/jobs.json"
  assert_eq "['a', 'b']" "$(_gl 'print(h.checks_red(h.pr_info(U)))')"
  sed_i 's/"head_pipeline":{"id":9}/"head_pipeline":null/' "$T/glab/mr_view.json"
  assert_eq "[] False" "$(_gl 'i = h.pr_info(U); print(i["checks"], h.checks_green(i))')"
}

test_gitlab_conflict() {
  _gl_setup
  sed_i 's/"detailed_merge_status":"mergeable"/"detailed_merge_status":"conflict"/' "$T/glab/mr_view.json"
  assert_eq "CONFLICTING" "$(_gl 'print(h.pr_info(U)["mergeable"])')"
}

test_gitlab_threads() {
  _gl_setup
  cat > "$T/glab/discussions.json" <<'J'
[{"notes":[{"system":false,"resolvable":true,"resolved":true,"author":{"username":"r1"},"body":"done one","position":{"new_path":"a.py","new_line":3}}]},
 {"notes":[{"system":false,"resolvable":true,"resolved":false,"author":{"username":"r2"},"body":"fix this","position":{"new_path":"b.py","new_line":7}},
           {"system":false,"resolvable":true,"resolved":false,"author":{"username":"me"},"body":"reply"}]},
 {"notes":[{"system":false,"resolvable":false,"author":{"username":"r3"},"body":"general note"}]},
 {"notes":[{"system":true,"resolvable":false,"author":{"username":"r3"},"body":"added 1 commit"}]}]
J
  assert_eq "[{'author': 'r2', 'body': 'fix this'}]" "$(_gl 'print(h.unresolved_threads(U))')"
  assert_eq "b.py 7" "$(_gl 't = [t for t in h.review_threads(U) if not t["resolved"]][0]; print(t["path"], t["line"])')"
  assert_eq "['general note']" "$(_gl 'print([c["body"] for c in h.pr_info(U)["comments"]])')"
}

test_gitlab_reviews() {
  _gl_setup
  echo '{"approved_by":[{"user":{"username":"ann"}}]}' > "$T/glab/approvals.json"
  echo '[{"user":{"username":"bob"},"state":"requested_changes"},{"user":{"username":"cy"},"state":"unreviewed"}]' > "$T/glab/reviewers.json"
  assert_eq "[('ann', 'APPROVED'), ('bob', 'CHANGES_REQUESTED')]" "$(_gl 'print([(r["author"], r["state"]) for r in h.pr_info(U)["reviews"]])')"
}

test_gitlab_mark_ready_and_merge_argv() {
  _gl_setup
  _gl 'h.mark_ready(U); h.merge(U, "abc")'
  assert_contains "$(cat "$T/glab.log")" "mr update 5 -R a/b/c/proj --ready"
  assert_contains "$(cat "$T/glab.log")" "mr merge 5 -R a/b/c/proj --squash --sha abc --yes"
}

test_gitlab_comment_posts_body_on_stdin() {
  _gl_setup
  _gl 'h.comment(U, "hi <!-- m -->")'
  assert_contains "$(cat "$T/glab.log")" "projects/a%2Fb%2Fc%2Fproj/merge_requests/5/notes"
  assert_contains "$(cat "$T/glab.log")" "api -X POST"
  assert_eq '{"body": "hi <!-- m -->"}' "$(cat "$T/glab.in")"
}

test_gitlab_search_prefix() {
  _gl_setup
  echo '[{"web_url":"u1","source_branch":"ai/EX-12-x","title":"t"},{"web_url":"u2","source_branch":"ai/EX-123-y","title":"t"}]' > "$T/glab/mr_list.json"
  assert_eq "u1" "$(_gl 'print(*h.search_prs("a/b/c/proj", "EX-12"))')"
  assert_contains "$(cat "$T/glab.log")" "mr list -R a/b/c/proj --search EX-12 --all --output json"
}

test_gitlab_search_finds_branch_only_match() {
  _gl_setup
  echo '[{"web_url":"u1","source_branch":"ai/EX-12-x","title":"t"}]' > "$T/glab/mr_list.json"
  echo '[{"web_url":"u1","source_branch":"ai/EX-12-x","title":"t"},{"web_url":"u3","source_branch":"ai/EX-12-z","title":"no key"},{"web_url":"u4","source_branch":"ai/EX-123-y","title":"t"}]' > "$T/glab/merge_requests.json"
  assert_eq "u1 u3" "$(_gl 'print(*h.search_prs("a/b/c/proj", "EX-12"))')"
  assert_contains "$(cat "$T/glab.log")" "projects/a%2Fb%2Fc%2Fproj/merge_requests?state=all&per_page=100&order_by=updated_at"
}

test_gitlab_glab_failure_raises() {
  _gl_setup; touch "$T/glab/fail"
  assert_contains "$(_gl 'h.mark_ready(U)' 2>&1 || true)" "GitHostError"
}

# --- Worker.find_prs on every pairing ---
_fp() {  # _fp <tracker type> <ticket json>: find_prs with a stub workspace and tracker
  PATH="$T/bin:$PATH" python3 -I -c "
import sys, json; sys.path.insert(0,'$FACTORY_ROOT/bin/lib')
from factory.worker import Worker
class Ref:
    def ref(self, tid): return 'EX-%s' % tid if '$1' == 'jira' else '#%s' % tid
class WS: pass
w = object.__new__(Worker); w.tracker = Ref(); w.ws = WS()
w.ws.tracker_cfg = {'type': '$1', 'repo': 'o/r'}
w.ws.repos_yaml = {'repos': [{'name': 'p', 'url': 'https://gitlab.com/a/b/c/proj.git'}, {'name': 'g', 'url': 'https://github.com/o/r'}]}
print(*w.find_prs(json.loads('''$2''')))"
}

test_find_prs_jira_gitlab() {
  _gl_setup
  echo '[{"web_url":"https://gitlab.com/a/b/c/proj/-/merge_requests/1","source_branch":"ai/EX-12-fix","title":"t"},{"web_url":"https://gitlab.com/a/b/c/proj/-/merge_requests/2","source_branch":"ai/EX-123-other","title":"t"}]' > "$T/glab/mr_list.json"
  printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/bin/gh"; chmod +x "$T/bin/gh"
  assert_eq "https://gitlab.com/a/b/c/proj/-/merge_requests/1" "$(_fp jira '{"id":"12","comments":[]}')"
}

test_find_prs_comment_gitlab_url() {
  _gl_setup
  printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/bin/gh"; chmod +x "$T/bin/gh"
  local body='see https://gitlab.com/a/b/c/proj/-/merge_requests/7. and https://gitlab.com/other/x/-/merge_requests/9'
  # Ticket JSON is built outside $(...): bash 3.2 brace-expands {a,b} in "..." nested in $(...).
  local t="{\"id\":\"12\",\"comments\":[{\"body\":\"$body\"}]}"
  assert_eq "https://gitlab.com/a/b/c/proj/-/merge_requests/7" "$(_fp jira "$t")"
}

test_find_prs_comment_urls_are_cut_at_the_number() {
  _gl_setup
  printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/bin/gh"; chmod +x "$T/bin/gh"
  local body='https://github.com/o/r/pull/12/files and https://github.com/o/r/pull/12#issuecomment-1'
  local t="{\"id\":\"12\",\"comments\":[{\"body\":\"$body\"}]}"
  assert_eq "https://github.com/o/r/pull/12" "$(_fp local "$t")"
  body='https://gitlab.com/a/b/c/proj/-/merge_requests/7/diffs and https://gitlab.com/a/b/c/proj/-/merge_requests/7#note_123'
  t="{\"id\":\"12\",\"comments\":[{\"body\":\"$body\"}]}"
  assert_eq "https://gitlab.com/a/b/c/proj/-/merge_requests/7" "$(_fp jira "$t")"
}
