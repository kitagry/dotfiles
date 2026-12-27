#!/usr/bin/env bash
# Prints one line listing tasks that look ready to archive (task-close.sh), for master's inbox; prints
# nothing when there is none. watch-tick.sh runs it after the per-task checks. Three times a day
# (09:30 / 13:30 / 17:30 JST; a missed time runs at the next tick).
#
# A task is a candidate when it has no worktree/tab, no booked wake-up (notes/wake-schedule.tsv), its
# coordinator is not working, and its ACTIONS.md has
#   nothing left            no open item (🔴 🟠 🟢) and no ⏳ item
#   only ⏳ left            no open item, but some ⏳ (waiting, no human work)
#   one reply closes it     exactly one open item
# always-on (the resident task), _archive and dot dirs are never listed.
# A task is listed once per state: it is hidden while its ACTIONS.md is unchanged and it was listed in the
# last 7 days, and while a line in <tasks_root>/.archive-keep (<task><TAB><signature><TAB><reason>) matches
# its signature (the bracketed value in the message, with or without the brackets).
# Output is for the inbox, so it names tasks only. bash 3.2 (launchd starts /bin/bash).
set -uo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib.sh"
root=$(tasks_root)
[ -d "$root" ] || exit 0

slot=$(tidy_slot_id)
[ -n "$slot" ] || exit 0
slot_file="$root/.archive-slot"
[ "$(cat "$slot_file" 2> /dev/null)" = "$slot" ] && exit 0
reported="$root/.archive-reported"
keep="$root/.archive-keep"
touch "$reported"
now=$(date +%s)

nothing="" waiting="" onereply="" newrep=""
for dir in "$root"/*/; do
  dir="${dir%/}"
  task=$(basename "$dir")
  case "$task" in _* | .* | always-on) continue ;; esac
  [ -f "$dir/TASK.md" ] && [ -f "$dir/ACTIONS.md" ] || continue
  [ -s "$dir/notes/wake-schedule.tsv" ] && continue
  # A monitoring task (own watch.d checks) is not finished, and a task touched in the last day may be new.
  ls "$dir"/watch.d/*.sh > /dev/null 2>&1 && continue
  [ -z "$(find "$dir/ACTIONS.md" "$dir/TASK.md" -mmin -1440 2> /dev/null)" ] || continue
  state=$(python3 "$script_dir/check-milestones.py" "$dir" 2>/dev/null) || continue
  bucket=nothing
  if [ "$state" = legacy ]; then
    open=$(grep -cE '^- \*\*(🔴|🟠|🟢)' "$dir/ACTIONS.md")
    wait=$(grep -cE '^- \*\*⏳' "$dir/ACTIONS.md")
    [ "$open" -le 1 ] || continue
    if [ "$open" -eq 1 ]; then bucket=onereply; elif [ "$wait" -gt 0 ]; then bucket=waiting; fi
  fi
  # Cheap checks done; the worktree and agent checks are slower.
  pane=$(task_pane "$task" 2> /dev/null || true)
  if [ -n "$pane" ]; then
    st=$(pane_agent "$pane" | jq -r '.agent_status // empty' 2> /dev/null || true)
    case "$st" in working | blocked) continue ;; esac
  fi
  [ -z "$("$script_dir/task-status.sh" "$task" 2> /dev/null)" ] || continue
  sig="$bucket:$(grep -E '^- \*\*(🔴|🟠|🟢|⏳)' "$dir/ACTIONS.md" | cksum | cut -d' ' -f1)"
  if awk -F'\t' -v t="$task" -v s="$sig" '{ k = $2; gsub(/^\[|\]$/, "", k) } $1 == t && k == s { f = 1 } END { exit !f }' "$keep" 2> /dev/null; then continue; fi
  last=$(awk -F'\t' -v t="$task" -v s="$sig" '$1 == t && $2 == s { d = $3 } END { print d }' "$reported")
  if [ -n "$last" ] && [ $((now - last)) -lt 604800 ]; then continue; fi
  newrep="${newrep:+$newrep$'\n'}$task"$'\t'"$sig"$'\t'"$now"
  case "$bucket" in
    nothing) nothing="${nothing:+$nothing, }$task [$sig]" ;;
    waiting) waiting="${waiting:+$waiting, }$task [$sig]" ;;
    onereply) onereply="${onereply:+$onereply, }$task [$sig]" ;;
  esac
done

# Recorded only after the whole pass: a pass killed by the watch's timeout prints nothing, so its tasks
# must not count as reported.
[ -z "$newrep" ] || printf '%s\n' "$newrep" >> "$reported"
printf '%s\n' "$slot" > "$slot_file"
[ -n "$nothing$waiting$onereply" ] || exit 0
msg="archive candidates:"
[ -z "$nothing" ] || msg="$msg nothing left: $nothing;"
[ -z "$waiting" ] || msg="$msg only waiting (⏳) left: $waiting;"
[ -z "$onereply" ] || msg="$msg one reply closes it: $onereply;"
echo "$msg close with task-close.sh <task> after a look, or keep one by appending '<task><TAB><signature, with or without the brackets><TAB><reason>' to $keep"
