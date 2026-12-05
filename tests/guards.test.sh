#!/usr/bin/env bash
# Tests for guards/: check-git-command, check-protected-path, scan-secrets.

G="$FACTORY_ROOT/guards"

# repo with origin whose HEAD -> main; cd into it.
_repo_with_origin() {
  local t; t="$(mktmp)"
  make_repo "$t/r"
  make_bare_from "$t/r" "$t/r.git"
  cd "$t/r"
}

_git_cmd() { "$G/check-git-command" "$1"; }

test_push_feature_allowed() { _repo_with_origin; assert_exit 0 _git_cmd "git push -u origin feat/x"; }
test_push_main_denied() { _repo_with_origin; assert_exit 2 _git_cmd "git push origin main"; }
test_push_head_colon_main_denied() { _repo_with_origin; assert_exit 2 _git_cmd "git push origin HEAD:main"; }
test_push_refs_heads_main_denied() { _repo_with_origin; assert_exit 2 _git_cmd "git push origin x:refs/heads/main"; }

test_bare_push_on_main_denied() {
  _repo_with_origin
  assert_exit 2 _git_cmd "git push"
  assert_exit 2 _git_cmd "git push origin"
  git switch -q -c feat
  assert_exit 0 _git_cmd "git push"
}

test_force_push_denied() {
  _repo_with_origin
  assert_exit 2 _git_cmd "git push --force-with-lease origin feat"
  assert_exit 2 _git_cmd "git push -f origin feat"
  assert_exit 2 _git_cmd "git push origin +feat"
}

test_gh_pr_merge_denied() { _repo_with_origin; assert_exit 2 _git_cmd "gh pr merge 12 --squash"; }
test_chained_command_denied() { _repo_with_origin; assert_exit 2 _git_cmd "git add . && git push origin main"; }
test_no_verify_denied() {
  _repo_with_origin
  assert_exit 2 _git_cmd "git commit -n -m x"
  assert_exit 2 _git_cmd "git commit --no-verify -m x"
  assert_exit 2 _git_cmd "git push --no-verify origin feat"
}
test_destructive_denied() {
  _repo_with_origin
  assert_exit 2 _git_cmd "git reset --hard HEAD~1"
  assert_exit 2 _git_cmd "git clean -fdx"
  assert_exit 2 _git_cmd "git branch -D main"
  assert_exit 2 _git_cmd "git checkout -- ."
  assert_exit 2 _git_cmd "git restore ."
}
test_non_git_allowed() { _repo_with_origin; assert_exit 0 _git_cmd "ls -la"; }
test_commit_message_mentioning_push_allowed() {
  _repo_with_origin
  assert_exit 0 _git_cmd "git commit -m 'never git push origin main'"
}
test_deny_reason_on_stderr() {
  _repo_with_origin
  local err; err="$(_git_cmd "git push origin main" 2>&1 >/dev/null || true)"
  assert_contains "$err" "main"
}

# ---- protected paths
_ws_with_protection() {
  WS="$(mktmp)/ws"
  make_workspace "$WS" '[{"name":"api","url":"file:///x/api.git","branch":"main","protected":["internal/wallet/**"]},{"name":"web","url":"file:///x/web.git","branch":"main"}]'
  yq -i '.protected = ["**/migrations/**"]' "$WS/.factory/repos.yaml"
  mkdir -p "$WS/repos/api/db/migrations" "$WS/repos/api/internal/wallet" "$WS/repos/web/internal/wallet"
}

test_protected_global_glob() { _ws_with_protection; assert_exit 2 "$G/check-protected-path" "$WS/repos/api/db/migrations/001.sql"; }
test_protected_global_glob_top_level() { _ws_with_protection; mkdir -p "$WS/repos/web/migrations"; assert_exit 2 "$G/check-protected-path" "$WS/repos/web/migrations/1.sql"; }
test_protected_repo_glob() {
  _ws_with_protection
  assert_exit 2 "$G/check-protected-path" "$WS/repos/api/internal/wallet/x.go"
  assert_exit 0 "$G/check-protected-path" "$WS/repos/web/internal/wallet/x.go"
}
test_unprotected_allowed() { _ws_with_protection; assert_exit 0 "$G/check-protected-path" "$WS/repos/api/internal/table/x.go"; }
test_relative_path_resolved() { _ws_with_protection; cd "$WS/repos/api"; assert_exit 2 "$G/check-protected-path" "internal/wallet/new.go"; }
test_path_outside_product_allowed() { local t; t="$(mktmp)"; assert_exit 0 "$G/check-protected-path" "$t/somewhere/file.txt"; }

# ---- secrets
_staged_repo() { local t; t="$(mktmp)"; make_repo "$t/r"; cd "$t/r"; }

test_secret_aws_key_blocked() {
  _staged_repo
  local key="AKIA$(printf 'ABCDEFGHIJKLMNOP')"
  echo "aws_key=$key" > creds.txt; git add creds.txt
  local err; err="$("$G/scan-secrets" --staged 2>&1 >/dev/null)" && _fail "expected deny"
  assert_exit 2 "$G/scan-secrets" --staged
  assert_not_contains "$err" "$key"
  assert_contains "$err" "creds.txt"
}
test_secret_private_key_blocked() {
  _staged_repo
  printf -- '-----BEGIN RSA PRIVATE KEY-----\nabc\n' > id_rsa; git add id_rsa
  assert_exit 2 "$G/scan-secrets" --staged
}
test_secret_clean_allowed() { _staged_repo; echo hello > a.txt; git add a.txt; assert_exit 0 "$G/scan-secrets" --staged; }
test_secret_file_mode() { local t; t="$(mktmp)"; echo "token = 'abcdefghijklmnopqrstuvwxyz'" > "$t/c.env"; assert_exit 2 "$G/scan-secrets" "$t/c.env"; }

test_remote_head_and_repos_yaml_branch_both_guarded() {
  local t; t="$(mktmp)"
  make_workspace "$t/ws" '[{"name":"api","url":"file:///x","branch":"develop"}]'
  make_repo "$t/src"
  make_bare_from "$t/src" "$t/api.git"
  git clone -q "$t/api.git" "$t/ws/repos/api"
  cd "$t/ws/repos/api"
  assert_exit 2 _git_cmd "git push origin main"      # the remote's default branch
  assert_exit 2 _git_cmd "git push origin develop"   # repos.yaml branch
  assert_exit 0 _git_cmd "git push origin feat/x"
}

# ---- glab and tracker adapters
_run_cmd() { FACTORY_RUN=1 "$G/check-git-command" "$1"; }

test_glab_mr_merge_denied() { _repo_with_origin; assert_exit 2 _git_cmd "glab mr merge 12 --squash"; assert_exit 2 _run_cmd "glab mr merge 12"; }
test_glab_mr_approve_denied() { _repo_with_origin; assert_exit 2 _git_cmd "glab mr approve 12"; assert_exit 2 _git_cmd "env glab mr approve 12"; }
test_glab_api_merge_denied() {
  _repo_with_origin
  assert_exit 2 _git_cmd "glab api -X PUT projects/1/merge_requests/2/merge"
  assert_exit 2 _git_cmd "glab api --method POST projects/1/merge_requests/2/approve"
  assert_exit 2 _git_cmd "bash -c 'glab api -X PUT projects/1/merge_requests/2/merge'"
}
test_glab_label_denied_in_run() { _repo_with_origin; assert_exit 2 _run_cmd "glab label create x"; assert_exit 0 _git_cmd "glab label list"; }
test_glab_issue_close_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab issue close 3"
  assert_exit 2 _run_cmd "glab mr close 3"
  assert_exit 2 _run_cmd "glab mr delete 3"
  assert_exit 0 _git_cmd "glab issue close 3"
}
test_glab_mr_update_label_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab mr update 3 --label factory:x"
  assert_exit 2 _run_cmd "glab mr update 3 --unlabel factory:x"
  assert_exit 2 _run_cmd "glab mr update 3 --remove-source-branch"
  assert_exit 2 _run_cmd "glab mr update 3 --ready"
  assert_exit 2 _run_cmd "glab mr update 3 --title t"   # in-run glab is allowlist-only
}
test_glab_api_put_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab api -X PUT projects/1/issues/3"
  assert_exit 2 _run_cmd "glab api --method=DELETE projects/1/labels/2"
  assert_exit 2 _run_cmd "glab api -XPOST projects/1/labels"
  assert_exit 2 _run_cmd "glab api projects/1/issues/3 -f state_event=close"
}
test_glab_mr_create_label_allowed_in_run() {
  _repo_with_origin
  assert_exit 0 _run_cmd "glab mr create --draft --label factory:x --title t"
}
test_glab_api_get_allowed_in_run() {
  _repo_with_origin
  assert_exit 0 _run_cmd "glab api projects/1/merge_requests/2"
  assert_exit 0 _run_cmd "glab api -X GET projects/1/merge_requests/2/notes"
  assert_exit 0 _run_cmd "glab mr view 2"
  assert_exit 0 _run_cmd "glab mr diff 2"
  assert_exit 0 _run_cmd "glab ci status"
}
test_glab_api_post_note_allowed_in_run() {
  _repo_with_origin
  assert_exit 0 _run_cmd "glab api -X POST projects/1/merge_requests/2/notes -f body=hi"
  assert_exit 0 _run_cmd "glab api -X POST projects/1/merge_requests -f title=t"
  assert_exit 0 _run_cmd "glab mr note 2 -m hi"
}
test_adapter_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "trackers/jira/adapter --workspace /w comment 1 hi"
  assert_exit 2 _run_cmd "python3 /f/trackers/github/adapter list"
  assert_exit 2 _run_cmd "bash -c '\$FACTORY_ROOT/trackers/gitlab/adapter x'"
  assert_exit 0 _git_cmd "trackers/jira/adapter --workspace /w list"
}

# ---- glab bypasses (R12)
test_glab_quick_action_in_note_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab mr note 2 -m /merge"
  assert_exit 2 _run_cmd "glab mr note 2 --message='ok
/approve'"
  assert_exit 2 _run_cmd "glab issue note 3 -m '/label ~x'"
  assert_exit 2 _run_cmd "glab api -X POST projects/1/merge_requests/2/notes -f body=/approve"
  assert_exit 2 _run_cmd "glab api -X POST projects/1/merge_requests -f title=t -f description=/merge"
  assert_exit 2 _run_cmd "glab mr create --title t --description '/ready'"
  assert_exit 0 _run_cmd "glab mr note 2 -m 'see /src/a.go for details'"
}
test_glab_unreadable_body_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab api -X POST projects/1/merge_requests/2/notes --input b.json"
  assert_exit 2 _run_cmd "glab api -X POST projects/1/merge_requests/2/notes -F body=@b.txt"
  assert_exit 2 _run_cmd "glab mr note 2"
  assert_exit 2 _run_cmd "glab mr create --fill"
  assert_exit 2 _run_cmd "glab mr create --fill-commit-body"
  assert_exit 2 _run_cmd "glab mr create -f"
}
test_glab_value_flag_shift_denied() {
  _repo_with_origin
  assert_exit 2 _git_cmd "glab mr -R g/p merge 1"
  assert_exit 2 _git_cmd "glab -R g/p mr approve 1"
  assert_exit 2 _git_cmd "glab mr --repo=g/p merge 1"
  assert_exit 2 _run_cmd "glab -R g/p issue close 1"
}
test_glab_alias_denied() {
  _repo_with_origin
  assert_exit 2 _git_cmd "glab mr accept 1"
  assert_exit 2 _git_cmd "glab alias set m 'mr merge'"
  assert_exit 2 _run_cmd "glab mr del 1"
}
test_glab_in_run_is_allowlist_only() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab repo delete g/p"
  assert_exit 2 _run_cmd "glab issue create --title t"
  assert_exit 2 _run_cmd "glab auth status"
  assert_exit 2 _run_cmd "glab api graphql -f query=x"
  assert_exit 0 _git_cmd "glab repo view"
  assert_exit 0 _run_cmd "glab ci view"
}
test_adapter_bypasses_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "cd trackers/jira && ./adapter list"
  assert_exit 2 _run_cmd "trackers//jira/adapter list"
  assert_exit 2 _run_cmd "python3 -u trackers/jira/adapter list"
  assert_exit 2 _run_cmd "python3.12 trackers/jira/adapter list"
  assert_exit 2 _run_cmd "bash trackers/jira/adapter list"
  assert_exit 0 _run_cmd "cd src && ./adapter list"
}
test_glab_api_merge_url_encoded_denied() {
  _repo_with_origin
  assert_exit 2 _git_cmd "glab api -X PUT projects/1/merge_requests/%32/merge"
  assert_exit 2 _git_cmd "glab api -X PUT projects/1/merge_requests/2%2Fmerge"
}

# ---- glab bypasses, round 2 (R12/R13)
test_glab_runtime_built_body_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab mr note 2 -m \$'ok
/approve'"
  assert_exit 2 _run_cmd 'glab mr note 2 -m "$(printf "\n/merge")"'
  assert_exit 2 _run_cmd 'glab mr note 2 -m "$B"'
  assert_exit 2 _run_cmd 'glab api -X POST projects/1/merge_requests/2/notes -f "body=$B"'
  assert_exit 2 _run_cmd 'glab mr create --title t -d "$X"'
  assert_exit 2 _run_cmd 'printf /merge | xargs -I{} glab mr note 2 -m {}'
  assert_exit 2 _run_cmd 'echo x | xargs glab mr view'
}
test_glab_api_query_on_write_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab api -X POST 'projects/1/merge_requests/2/notes?body=/merge'"
  assert_exit 0 _run_cmd "glab api 'projects/1/merge_requests/2/notes?per_page=5'"
}
test_glab_api_fragment_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab api -X POST 'projects/1/repository/commits#/notes' -f branch=main"
  assert_exit 2 _run_cmd "glab api -X POST 'projects/1/merge_requests/2/notes#x' -f body=hi"
}
test_glab_api_method_spoof_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab api -X PUT 'projects/1/issues/5#/notes' -f labels=done -f --method=POST"
  assert_exit 2 _run_cmd "glab api -X PUT projects/1/issues/5 -H --method=GET"
  assert_exit 2 _run_cmd "glab api -X GET --method POST projects/1/merge_requests/2/notes -f body=hi"
}
test_hash_in_word_does_not_hide_commands() {
  _repo_with_origin
  assert_exit 2 _git_cmd "echo a#b; git push --force origin feat"
  assert_exit 2 _git_cmd "echo a#b; glab mr merge 1"
  assert_exit 2 _git_cmd "echo a#b; gh pr merge 1"
}

# ---- round 3 (R14)
test_glab_api_short_clusters_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab api projects/1/merge_requests/2/notes -if body=/merge"
  assert_exit 2 _run_cmd "glab api -iXPUT 'projects/1/issues/5?state_event=close'"
  assert_exit 2 _run_cmd "glab api -iXPUT projects/1/issues/5"
  assert_exit 2 _run_cmd "glab api -iz projects/1/issues/5"
  assert_exit 0 _run_cmd "glab api -i projects/1/merge_requests/2"
  assert_exit 0 _run_cmd "glab api -iXPOST projects/1/merge_requests/2/notes -fbody=hi"
}
test_wrappers_hide_nothing() {
  _repo_with_origin
  assert_exit 2 _git_cmd "eval 'gh pr merge 1'"
  assert_exit 2 _git_cmd 'eval "git push --force origin feat"'
  assert_exit 2 _git_cmd "env -S 'glab mr merge 1'"
  assert_exit 2 _git_cmd "env --split-string='gh pr merge 1'"
  assert_exit 2 _git_cmd "find . -exec gh pr merge 1 \;"
  assert_exit 2 _git_cmd "find . -execdir glab mr merge 1 \;"
  assert_exit 2 _git_cmd "find . -ok git push --force origin feat \;"
  assert_exit 2 _git_cmd "find . -okdir gh pr merge 1 +"
  assert_exit 2 _git_cmd "parallel glab mr merge ::: 1"
  assert_exit 2 _git_cmd "parallel -j2 gh pr merge {} ::: 1 2"
  assert_exit 2 _git_cmd "xargs -d , git push --force origin feat"
  assert_exit 2 _git_cmd "echo 1 | xargs -d , gh pr merge"
  assert_exit 2 _git_cmd "echo 1 | xargs -E eof -a f glab mr merge"
  assert_exit 0 _git_cmd "find . -name '*.go' -exec ls {} \;"
  assert_exit 0 _git_cmd "eval 'echo hi'"
  assert_exit 0 _git_cmd "echo 1 | xargs -d , echo"
}
test_glab_body_expansion_follows_quoting() {
  _repo_with_origin
  assert_exit 0 _run_cmd "glab mr create -t \"feat: x\" -d 'Uses \`foo\` helper'"
  assert_exit 0 _run_cmd "glab mr create -t t -d 'costs \$5'"
  assert_exit 0 _run_cmd "glab mr note 2 -m 'literal {} and \$HOME'"
  assert_exit 2 _run_cmd "glab mr create -t t -d \"costs \$5\""
  assert_exit 2 _run_cmd "glab mr create -t t -d \"Uses \`foo\` helper\""
  assert_exit 2 _run_cmd "glab mr create -t t -d \$X"
}

# ---- round 4
test_wrapper_substitution_into_glab_denied() {
  _repo_with_origin
  assert_exit 2 _run_cmd "parallel glab mr note 1 -m {} ::: /merge"
  assert_exit 2 _run_cmd "parallel glab mr note 1 -m ::: /merge"
  assert_exit 2 _run_cmd "find . -name x -exec glab mr note 1 -m {} \;"
  assert_exit 2 _git_cmd "echo merge | xargs gh pr"
  assert_exit 2 _git_cmd "echo --force | xargs git push origin feat"
  assert_exit 0 _git_cmd "git ls-files -z | xargs -0 git add"
}
test_env_split_string_reanalysed() {
  _repo_with_origin
  assert_exit 2 _run_cmd "env -S 'xargs -I{} glab mr note 1 -m {}'"
  assert_exit 2 _git_cmd "env -iS 'gh pr merge 1'"
  assert_exit 2 _git_cmd "env --sp 'gh pr merge 1'"
  assert_exit 2 _git_cmd "env - gh pr merge 1"
}
test_parallel_command_strings_checked() {
  _repo_with_origin
  assert_exit 2 _git_cmd 'parallel "gh pr merge {}" ::: 1'
  assert_exit 2 _git_cmd "parallel -j2 'gh pr merge' ::: 1"
  assert_exit 2 _git_cmd "parallel ::: 'gh pr merge 1'"
  assert_exit 2 _git_cmd 'parallel echo "x; gh pr merge 1" ::: 1'
}
test_wrapper_value_options_skipped() {
  _repo_with_origin
  assert_exit 2 _git_cmd "xargs --max-args 1 gh pr merge"
  assert_exit 2 _git_cmd "xargs --delimiter , gh pr merge"
  assert_exit 2 _git_cmd "xargs --replace gh pr merge"
  assert_exit 2 _git_cmd "timeout --signal KILL 5 glab mr merge 1"
  assert_exit 2 _git_cmd "timeout --kill-after 1 5 gh pr merge 1"
  assert_exit 2 _git_cmd "timeout --weird X 5 gh pr merge 1"
  assert_exit 2 _git_cmd "sudo -u root gh pr merge 1"
  assert_exit 2 _git_cmd "sudo -nu root gh pr merge 1"
  assert_exit 2 _git_cmd "doas -u root glab mr merge 1"
  assert_exit 0 _run_cmd "timeout 5 git status"
  assert_exit 0 _run_cmd "timeout -s KILL 5 git status"
  assert_exit 0 _git_cmd "sudo -n true"
}
test_exe_program_names_normalised() {
  _repo_with_origin
  assert_exit 2 _git_cmd "gh.exe pr merge 1"
  assert_exit 2 _git_cmd "GLAB.EXE mr merge 1"
  assert_exit 2 _git_cmd "C:/tools/git.exe push --force origin feat"
  assert_exit 2 _run_cmd "py -3 trackers/jira/adapter list"
}
test_runtime_command_words_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd '$(echo gh) pr merge 1'
  assert_exit 2 _run_cmd 'eval "$(echo gh pr merge 1)"'
  assert_exit 2 _run_cmd '`echo gh` pr merge 1'
  assert_exit 2 _run_cmd '$GH pr merge 1'
  assert_exit 2 _run_cmd 'bash -c "$X"'
  assert_exit 2 _run_cmd 'env -S "$X"'
  assert_exit 0 _run_cmd "bash -c 'echo \$HOME'"
  assert_exit 0 _run_cmd 'x=$(git rev-parse HEAD)'
}
test_hash_comment_ends_at_newline() {
  _repo_with_origin
  assert_exit 2 _git_cmd "echo a # it's
git push --force origin feat # it's"
  assert_exit 0 _git_cmd "echo hi # gh pr merge 1"
  assert_exit 0 _run_cmd 'git commit -m "fix #12"'
  assert_exit 0 _run_cmd 'gh pr comment 1 -b "see #3"'
  assert_exit 0 _run_cmd "git log --format='%H;%s'"
}
test_glab_api_f_cluster_without_field_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "glab api projects/1/merge_requests/2/notes -fi body=/merge"
  assert_exit 2 _run_cmd "glab api projects/1/merge_requests/2/notes -Fi body=/merge"
  assert_exit 0 _run_cmd "glab api -iXPOST projects/1/merge_requests/2/notes -fbody=hi"
  assert_exit 0 _run_cmd 'glab mr note 2 -m "LGTM"'
}

# ---- round 5
test_wrapper_net_ignores_later_arguments() {
  _repo_with_origin
  local c
  for c in "timeout -s TERM 30 npm test -- --grep git" "nice -n 10 grep -r git ." "xargs -n 1 echo git" \
           "xargs -I{} cp {} gh" "sudo -u app ls git" "parallel echo git ::: 1"; do
    assert_exit 0 _git_cmd "$c"
  done
  assert_exit 0 _run_cmd "timeout -s TERM 30 npm test -- --grep git"
  assert_exit 0 _run_cmd "xargs -I{} cp {} gh"
  assert_exit 2 _git_cmd "timeout --weird X 5 gh pr merge 1"
  assert_exit 2 _git_cmd "sudo -E -X gh pr merge 1"
  assert_exit 2 _git_cmd "parallel --weird X gh pr merge ::: 1"
}
test_git_program_config_checked() {
  _repo_with_origin
  assert_exit 2 _git_cmd "git -c core.pager='gh pr merge 1' log"
  assert_exit 2 _git_cmd "git -c credential.helper='!gh pr merge 1' fetch"
  assert_exit 2 _git_cmd "git -c diff.x.textconv='gh pr merge 1' diff"
  assert_exit 2 _git_cmd "git config --file f core.pager 'gh pr merge 1'"
  assert_exit 2 _git_cmd "GIT_PAGER='gh pr merge 1' git log"
  assert_exit 2 _git_cmd "export GIT_PAGER='gh pr merge 1'; git log"
  assert_exit 2 _git_cmd "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.pager GIT_CONFIG_VALUE_0='gh pr merge 1' git log"
  assert_exit 2 _run_cmd "git -c core.editor=vim commit"
  assert_exit 2 _run_cmd "git -c core.sshCommand=ssh fetch"
  assert_exit 2 _run_cmd "git -c include.path=/tmp/x log"
  assert_exit 2 _run_cmd "GIT_SSH_COMMAND=ssh git fetch"
  assert_exit 2 _run_cmd "GIT_EXTERNAL_DIFF=x git diff"
  assert_exit 2 _run_cmd "GIT_CONFIG_PARAMETERS=x git log"
  assert_exit 0 _git_cmd "git -c core.editor=vim commit"
  local c
  for c in "git -c user.name=x commit -m y" "git -c color.ui=false log" "GIT_AUTHOR_NAME=x git commit -m y"; do
    assert_exit 0 _git_cmd "$c"
    assert_exit 0 _run_cmd "$c"
  done
}
test_windows_script_extensions_normalised() {
  _repo_with_origin
  assert_exit 2 _git_cmd "gh.cmd pr merge 1"
  assert_exit 2 _git_cmd "glab.bat mr merge 1"
  assert_exit 2 _git_cmd "GIT.COM push --force origin feat"
}
test_watch_is_a_wrapper() {
  _repo_with_origin
  assert_exit 2 _git_cmd "watch -n 5 gh pr merge 1"
  assert_exit 2 _git_cmd "watch 'gh pr merge 1'"
  assert_exit 2 _git_cmd "watch -d -t -n1 'glab mr merge 1'"
  assert_exit 2 _git_cmd "watch -x gh pr merge 1"
  assert_exit 0 _git_cmd "watch -n 5 git status"
}
test_shell_reading_stdin_denied_in_run() {
  _repo_with_origin
  assert_exit 2 _run_cmd "echo 'gh pr merge 1' | bash"
  assert_exit 2 _run_cmd "echo x | sh"
  assert_exit 2 _run_cmd "bash <<< 'gh pr merge 1'"
  assert_exit 2 _run_cmd "bash < cmds.txt"
  assert_exit 0 _run_cmd "bash script.sh"
  assert_exit 0 _run_cmd "source env.sh"
  assert_exit 0 _run_cmd ". ./env.sh"
  assert_exit 2 _git_cmd "bash --norc -c 'gh pr merge 1'"
  assert_exit 2 _git_cmd "bash --rcfile x -c 'gh pr merge 1'"
  assert_exit 0 _git_cmd "bash script.sh"
  assert_exit 0 _run_cmd 'bash -c "git status"'
  assert_exit 0 _run_cmd "pnpm run test"
  assert_exit 0 _run_cmd "make test"
  assert_exit 0 _git_cmd "./scripts/test.sh"
}
test_plain_shell_scripts_allowed_in_run() {
  _repo_with_origin
  local c
  for c in "bash scripts/test.sh" "sh ./scripts/lint.sh" "bash -e scripts/test.sh" "env bash x.sh" \
           "timeout 5 bash x.sh" "source env.sh" ". ./env.sh"; do
    assert_exit 0 _run_cmd "$c"
  done
  for c in "echo gh pr merge 1 | bash" "bash /dev/stdin <<< x" "bash <(echo x)" "bash -s" "bash -" \
           "bash x.sh < in" "bash /proc/self/fd/0" 'bash $X' "source /dev/stdin" ". <(echo x)"; do
    assert_exit 2 _run_cmd "$c"
  done
}
test_pager_editor_noops_allowed_in_run() {
  _repo_with_origin
  local c
  for c in "GIT_PAGER=cat git log" "PAGER=cat git log" "git -c core.pager=cat log" "GIT_PAGER= git log" \
           "git -c pager.log=false log" "GIT_EDITOR=true git rebase --continue" \
           "git -c core.editor=true commit -m x" "git -c credential.helper= fetch" "EDITOR=true npm test" \
           "export PAGER=cat" "PAGER=: git log" "PAGER='less -R' git log" "PAGER='less -FRX' git log"; do
    assert_exit 0 _run_cmd "$c"
  done
  for c in "GIT_PAGER='gh pr merge 1' git log" "git -c core.pager=vim log" "git -c core.pager='less -X' log" \
           "GIT_EDITOR=vim git commit" "git -c core.sshCommand=ssh fetch" "export PAGER='gh pr merge 1'"; do
    assert_exit 2 _run_cmd "$c"
  done
}
test_gh_pr_edit_in_run_only_replaces_the_description() {
  _repo_with_origin
  assert_exit 0 _run_cmd "gh pr edit --body-file body.md 12"
  assert_exit 0 _run_cmd "gh pr edit 12 -F body.md"
  assert_exit 2 _run_cmd "gh pr edit --body-file body.md --base main 12"
  assert_exit 2 _run_cmd "gh pr edit --body-file body.md --add-label approved 12"
  assert_exit 2 _run_cmd "gh pr edit --title x 12"
  assert_exit 2 _run_cmd "gh pr edit 12"
  assert_exit 0 _git_cmd "gh pr edit --base main 12"
}
test_gh_pr_review_in_run_only_comments() {
  _repo_with_origin
  # the PR number may come first: the allowlist entry is the bare command, the guard checks the flags
  assert_exit 0 _run_cmd "gh pr review 12 --comment --body-file review.md"
  assert_exit 0 _run_cmd "gh pr review --comment --body-file review.md 12"
  assert_exit 0 _run_cmd "gh pr review 12 -c -b ok"
  assert_exit 0 _run_cmd "gh pr review 12 --comment --body=ok"
  assert_exit 2 _run_cmd "gh pr review 12 --approve"
  assert_exit 2 _run_cmd "gh pr review 12 --request-changes --body x"
  assert_exit 2 _run_cmd "gh pr review 12 --comment --approve"
  assert_exit 2 _run_cmd "gh pr review 12 -a"
  assert_exit 2 _run_cmd "gh pr review 12"
  assert_exit 0 _git_cmd "gh pr review 12 --approve"
}
