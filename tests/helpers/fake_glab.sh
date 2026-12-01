#!/usr/bin/env bash
# A fake `glab` for tests. Usage: fake_glab <bindir>   (needs $T, the test's temp dir)
# Every call appends its argv to $T/glab.log. Answers come from fixture files in $T/glab/:
#   glab mr view ...   -> mr_view.json
#   glab mr list ...   -> mr_list.json
#   glab api <url>     -> <last path segment of url, query dropped>.json
#                         (jobs, approvals, reviewers, discussions, diffs, notes; the project's MR list is merge_requests.json)
# A missing fixture answers `[]`. With `--input -`, stdin is saved to $T/glab.in.
# Any other call (mr update, mr merge) just succeeds. A file $T/glab/fail makes every call exit 1 with "boom".
fake_glab() {
  local bindir="$1"
  mkdir -p "$bindir" "$T/glab"
  cat > "$bindir/glab" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$T/glab.log"
[[ -f "$T/glab/fail" ]] && { echo boom >&2; exit 1; }
f=""
case "\$1 \$2" in
  "mr view") f=mr_view ;;
  "mr list") f=mr_list ;;
  api*)
    url=""
    for a in "\$@"; do
      case "\$a" in projects/*) url="\$a" ;; esac
      [[ "\$a" == "--input" ]] && cat > "$T/glab.in"
    done
    url="\${url%%\?*}"; f="\${url##*/}" ;;
esac
if [[ -n "\$f" ]]; then
  if [[ -f "$T/glab/\$f.json" ]]; then cat "$T/glab/\$f.json"; else echo '[]'; fi
fi
SH
  chmod +x "$bindir/glab"
}
