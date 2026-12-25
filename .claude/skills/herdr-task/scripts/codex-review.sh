#!/usr/bin/env bash
# Second review pass: asks codex to review a branch's diff before the PR is made,
# after Claude's /code-review high --fix. Read-only: codex prints findings, it
# does not change files; the caller (Claude) decides what to fix.
#
# Usage: codex-review.sh [--base <branch>] [--timeout <minutes>] [<dir>]
#   <dir>      a repo or worktree (default: the current directory)
#   --base     branch to diff against (default: origin's default branch; main/master)
#   --timeout  give up after this many minutes (default 15)
#
# Runs only on a machine whose ~/.config/herdr-task/config has sub_agent=codex (codex is a
# work-machine subscription); anywhere else it exits 2 without calling codex.
#
# Only committed changes are reviewed (commit first). Exit: 0 reviewed (findings,
# if any, on stdout) / 1 codex failed, timed out or base branch not found /
# 2 usage, sub_agent is not codex, codex missing or no committed diff / 3 picker blocked the review
set -uo pipefail

base="" timeout_min=15 dir=.
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="${2:?--base needs a branch}"; shift 2 ;;
    --timeout) timeout_min="${2:?--timeout needs minutes}"; shift 2 ;;
    -h|--help) sed -n 2,16p "$0"; exit 0 ;;
    -*) echo "usage: $0 [--base <branch>] [--timeout <minutes>] [<dir>]" >&2; exit 2 ;;
    *) dir="$1"; shift ;;
  esac
done

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib.sh"
if [ "$(sub_agent)" != codex ]; then
  echo "skipped: sub_agent is not codex on this machine ($(herdr_task_config))" >&2
  exit 2
fi

if codex_primary; then pick_agent >/dev/null || exit 3; fi

cd "$dir" || { echo "ERROR: cannot cd to $dir" >&2; exit 2; }
if ! command -v codex > /dev/null; then
  echo "ERROR: codex is not installed on this machine" >&2
  exit 2
fi
base=${base#origin/}
if [ -z "$base" ]; then
  # origin/HEAD may be unset in a fresh clone; fall back to main, then master.
  base=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')
  if [ -z "$base" ]; then
    for b in main master; do
      if git rev-parse --verify -q "refs/remotes/origin/$b" > /dev/null; then base=$b; break; fi
    done
  fi
fi
if [ -z "$base" ] || ! git rev-parse --verify -q "refs/remotes/origin/$base" > /dev/null; then
  # exit 1, not 2: the caller may skip on 2, and a wrong base must not skip the review silently.
  echo "ERROR: cannot find origin/${base:-<default branch>} (pass --base <branch>)" >&2
  exit 1
fi
# `codex review --base` reviews committed changes only (it cannot be combined with
# --uncommitted), so judge "nothing to review" on the commits alone.
if [ -z "$(git diff --stat "origin/$base"...HEAD 2>/dev/null)" ]; then
  echo "nothing to review against origin/$base (commit first: uncommitted changes are not reviewed)" >&2
  exit 2
fi
if [ -n "$(git status --porcelain)" ]; then
  echo "WARN: uncommitted changes are not covered by this review" >&2
fi

# `codex review` has no flag to wait or give up, and macOS has no `timeout`, so
# bound it with a watchdog. CODEX_REVIEW_TIMEOUT_SECS overrides the limit (tests).
secs=${CODEX_REVIEW_TIMEOUT_SECS:-$((timeout_min * 60))}
codex review --base "origin/$base" &
pid=$!
( sleep "$secs"; kill "$pid" ) > /dev/null 2>&1 &
wd=$!
wait "$pid"
rc=$?
pkill -P "$wd" 2> /dev/null
kill "$wd" 2> /dev/null
wait "$wd" 2> /dev/null
if [ "$rc" -ne 0 ]; then
  echo "ERROR: codex review failed or timed out (exit $rc)" >&2
  exit 1
fi
