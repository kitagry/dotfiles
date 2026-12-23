#!/usr/bin/env bash
# Common watch check (every task, cwd = the task dir): three times a day (09:30 / 13:30 / 17:30 JST, a
# missed time runs at the next tick) it finds worktrees whose work is finished and wakes the coordinator
# to remove them. A worktree counts when merged-check.sh says OK, it has no uncommitted changes, and its
# PR is merged or closed. Tab-less worktrees count too. Silent (no wake) when there is none.
#
# Skipped: the coordinator is working, the task has a wake-up booked (notes/wake-schedule.tsv), or a
# worktree the coordinator chose to keep. A keep reason is a line in notes/keep-tabs:
#   <name><TAB><signature><TAB><reason>
# where the signature is the one the message printed; a keep line hides the worktree until its commit or
# PR state changes. Anything not kept is asked again at most once a day.
# Runs within the watch's 60 s limit: it stops early (and retries next tick) when time is short.
# bash 3.2 (launchd starts /bin/bash).
set -uo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/../lib.sh"
state="${WATCH_STATE_DIR:-.}"
task="${HERDR_TASK:-$(basename "$PWD")}"
dir="${HERDR_TASK_DIR:-$PWD}"

slot=$(tidy_slot_id)
[ -n "$slot" ] || exit 0
[ "$(cat "$state/tidy-tabs.slot" 2> /dev/null)" = "$slot" ] && exit 0

finish() { printf '%s\n' "$slot" > "$state/tidy-tabs.slot"; }

# A booked wake-up means the coordinator is waiting for something: leave it alone this slot.
if [ -s "$dir/notes/wake-schedule.tsv" ]; then finish; exit 0; fi

pane=$(task_pane "$task" 2> /dev/null || true)
if [ -n "$pane" ]; then
  st=$(pane_agent "$pane" | jq -r '.agent_status // empty' 2> /dev/null || true)
  # Working or blocked: try again at the next tick rather than skipping the slot.
  case "$st" in working | blocked) exit 0 ;; esac
fi

# merged-check and the PR lookup use the GraphQL quota shared with every task.
left=$(gh api rate_limit --jq .resources.graphql.remaining 2> /dev/null || echo 0)
[ "${left:-0}" -ge 500 ] || exit 0

today=$(TZ=Asia/Tokyo date +%F)
asked="$state/tidy-tabs.asked"
touch "$asked"
found="" asked_now=""
n=0
start=$SECONDS
while IFS=$'\t' read -r name branch rest; do
  [ -n "$name" ] || continue
  case "$rest" in *adopted*) continue ;; esac
  # Out of time: report what was found, and leave the slot open so the next tick continues.
  if [ $((SECONDS - start)) -ge 30 ]; then incomplete=1; break; fi
  wt="$dir/$name"
  reason=$(bash "$script_dir/../merged-check.sh" "$wt" 2> /dev/null < /dev/null) || continue
  # The PR state comes from merged-check's reason. A worktree with nothing ahead and no PR is a fresh
  # checkout, not a finished one.
  case "$reason" in
    *"PR merged"* | *"(PR: MERGED)"*) pr=MERGED ;;
    *"PR closed"* | *"(PR: CLOSED)"*) pr=CLOSED ;;
    *) continue ;;
  esac
  sig=$(git -C "$wt" rev-parse --short=8 HEAD):$pr
  # A kept worktree stays hidden while its signature is unchanged.
  if awk -F'\t' -v n="$name" -v s="$sig" '{ k = $2; gsub(/^\[|\]$/, "", k) } $1 == n && k == s { f = 1 } END { exit !f }' "$dir/notes/keep-tabs" 2> /dev/null; then
    continue
  fi
  # Asked today already (and neither kept nor removed): leave it for tomorrow.
  if awk -F'\t' -v n="$name" -v d="$today" '$1 == n && $2 == d { f = 1 } END { exit !f }' "$asked"; then
    continue
  fi
  asked_now="${asked_now:+$asked_now$'\n'}$name"$'\t'"$today"
  found="${found:+$found, }$name [$sig]"
  n=$((n + 1))
  [ "$n" -lt 8 ] || break
done < <("$script_dir/../task-status.sh" "$task" 2> /dev/null || true)

[ "${incomplete:-0}" = 1 ] || finish
[ -n "$found" ] || exit 0
# Recorded only now: a check killed by the watch's timeout loses its output, so it must not count as asked.
printf '%s\n' "$asked_now" >> "$asked"
echo "tidy: finished worktrees with nothing to lose (merged-check OK, PR merged/closed): $found. Remove each with ~/.claude/skills/herdr-task/scripts/task-remove-repo.sh $task <name> (add --force when it says unpushed after a squash merge). If one is still needed, keep it by appending a line to notes/keep-tabs: <name><TAB><signature, with or without the brackets><TAB><reason>. No reply needed."
