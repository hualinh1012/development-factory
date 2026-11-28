#!/usr/bin/env bash
# runlog_append <json>: append one JSON line to <runs dir>/<date>.jsonl.
runlog_append() {
  local dir="${FACTORY_RUNS_DIR:-$FACTORY/runs}"
  mkdir -p "$dir"
  printf '%s\n' "$(jq -c . <<<"$1")" >> "$dir/$(date +%F).jsonl"
}
