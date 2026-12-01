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
