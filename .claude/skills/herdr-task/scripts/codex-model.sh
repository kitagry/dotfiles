#!/usr/bin/env bash
# Lists the models codex offers this account (from its models_cache.json) and switches the
# `model` in ~/.codex/config.toml. A model that the account's seat does not include is not in
# the cache, so a model that "should be there" after a seat change shows up here first.
#
# Usage: codex-model.sh [list]            models, the current one marked with *
#        codex-model.sh find <regex>      only the models whose slug or name matches (case-insensitive)
#        codex-model.sh set [--force] <slug>
#                                         set `model = "<slug>"` in config.toml (a backup is kept
#                                         next to it); refuses a slug that is not in the cache
#                                         unless --force (a model can run before the cache lists it:
#                                         check with `codex exec` afterwards)
#
# The cache is refreshed by codex itself (its fetched_at is printed), usually when a codex session
# starts: if a new model is missing, start codex once (`codex exec --skip-git-repo-check -s read-only hi`)
# and look again. Sessions already running keep their model; new tabs read config.toml.
# CODEX_HOME overrides ~/.codex (tests).
set -euo pipefail

home="${CODEX_HOME:-$HOME/.codex}"
cache="$home/models_cache.json"
config="$home/config.toml"

usage() { echo "usage: $0 [list | find <regex> | set [--force] <slug>]" >&2; exit 2; }
command -v jq > /dev/null || { echo "ERROR: jq is required" >&2; exit 1; }
[ -f "$cache" ] || { echo "ERROR: $cache not found; start codex once to create it" >&2; exit 1; }

current() {
  # Top-level `model = "..."` only (before the first [table]).
  [ -f "$config" ] || return 0
  awk '/^\[/ {exit} /^[[:space:]]*model[[:space:]]*=/ {gsub(/^[^"]*"|".*$/, ""); print; exit}' "$config"
}

show() { # <jq filter on .slug / .display_name>
  local cur; cur=$(current)
  echo "cache fetched_at: $(jq -r '.fetched_at // "?"' "$cache")"
  jq -r --arg cur "$cur" --arg re "${1:-}" '
    .models[]
    | select(.visibility != "hide")
    | select($re == "" or ((.slug + " " + (.display_name // "")) | test($re; "i")))
    | "\(if .slug == $cur then "*" else " " end) \(.slug)\t\(.display_name // "")"' "$cache"
}

case "${1:-list}" in
  list) [ $# -le 1 ] || usage; show "" ;;
  find) [ $# -eq 2 ] || usage; show "$2" ;;
  set)
    force=0
    if [ "${2:-}" = "--force" ]; then force=1; shift; fi
    [ $# -eq 2 ] || usage
    slug="$2"
    # --force skips the cache check, so keep the slug from breaking the toml line / awk -v escapes.
    case "$slug" in ''|*[!A-Za-z0-9._:/-]*|-*) echo "ERROR: invalid model slug: $slug" >&2; exit 2 ;; esac
    if [ "$force" -eq 0 ] && ! jq -e --arg s "$slug" '.models[] | select(.slug == $s and .visibility != "hide")' "$cache" > /dev/null; then
      echo "ERROR: $slug is not offered to this account (not in $cache). Available:" >&2
      show "" >&2
      exit 1
    fi
    [ -f "$config" ] || { echo "ERROR: $config not found" >&2; exit 1; }
    # config.toml may be a symlink (dotfiles); write through it instead of replacing the link.
    if [ -L "$config" ]; then
      target=$(readlink "$config")
      case "$target" in /*) config="$target" ;; *) config="$(dirname "$config")/$target" ;; esac
    fi
    before=$(current)
    cp "$config" "$config.bak"
    tmp=$(mktemp "$config.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    # Replace the top-level model line; add one before the first table when there is none.
    awk -v slug="$slug" '
      !done && /^\[/ { if (!set) print "model = \"" slug "\""; set = 1; done = 1 }
      !done && /^[[:space:]]*model[[:space:]]*=/ { print "model = \"" slug "\""; set = 1; next }
      { print }
      END { if (!set) print "model = \"" slug "\"" }' "$config" > "$tmp"
    cat "$tmp" > "$config"
    echo "model = \"$slug\" (was: ${before:-unset}); backup: $config.bak"
    ;;
  *) usage ;;
esac
