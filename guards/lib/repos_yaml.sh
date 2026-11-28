#!/usr/bin/env bash
# Bash helpers for reading a workspace's repos.yaml.

# find_repos_yaml <start_dir>: echo nearest repos.yaml at or above start_dir.
find_repos_yaml() {
  local d; d="$(cd "$1" 2>/dev/null && pwd)" || return 0
  while :; do
    [[ -f "$d/repos.yaml" ]] && { echo "$d/repos.yaml"; return 0; }
    [[ "$d" == "/" ]] && return 0
    d="$(dirname "$d")"
  done
}

# yaml_json <file>: print the YAML file as JSON.
yaml_json() { yq -o=json '.' "$1"; }
