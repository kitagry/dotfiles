#!/usr/bin/env bash
# Books a one-shot wake-up for a task's coordinator: the shared watcher (watch.common.d/due.sh) wakes it with
# the text once the time has passed (up to 30 minutes late). Use it where a Claude coordinator would use a
# one-shot CronCreate / ScheduleWakeup, so the coordinator can run on codex.
#
# Usage: schedule-wake.sh <task> <when> <what to do>
#   <when>  +<N>m / +<N>h from now, or a UTC time like 2026-12-17T09:30:00Z
# Writes <tasks_root>/<task>/notes/wake-schedule.tsv (one line per wake-up).
set -euo pipefail

usage() { sed -n 2,8p "$0" >&2; exit 2; }
[ $# -ge 3 ] || usage
task="$1" when="$2"; shift 2
what="$*"
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib.sh"
validate_task_name "$task"
dir=$(task_dir "$task")
[ -d "$dir" ] || { echo "ERROR: no task dir $dir" >&2; exit 1; }

fmt_epoch() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2> /dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
# 10# keeps a leading zero ("+08m") from being read as octal.
if [[ "$when" =~ ^\+([0-9]+)m$ ]]; then
  at=$(fmt_epoch $(($(date +%s) + 10#${BASH_REMATCH[1]} * 60)))
elif [[ "$when" =~ ^\+([0-9]+)h$ ]]; then
  at=$(fmt_epoch $(($(date +%s) + 10#${BASH_REMATCH[1]} * 3600)))
elif [[ "$when" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
  at="$when"
else
  usage
fi
what=$(printf '%s' "$what" | tr '\t\n' '  ')
[ -n "$what" ] || usage
mkdir -p "$dir/notes"
# due.sh rewrites this file under the same lock; without it an append during its rewrite is lost.
lock="$dir/notes/.wake-lock"
for _ in $(seq 1 50); do
  mkdir "$lock" 2> /dev/null && break
  [ -n "$(find "$lock" -maxdepth 0 -mmin +2 2> /dev/null)" ] && rm -rf "$lock"
  sleep 0.1
done
printf '%s\t%s\n' "$at" "$what" >> "$dir/notes/wake-schedule.tsv"
rmdir "$lock" 2> /dev/null || true
echo "booked: $at  $what"
