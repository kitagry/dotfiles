#!/usr/bin/env bash
# Books a one-shot wake-up for a task's coordinator: the shared watcher (watch.common.d/due.sh) wakes it with
# the text once the time has passed (up to 30 minutes late). Use it where a Claude coordinator would use a
# one-shot CronCreate / ScheduleWakeup, so the coordinator can run on codex.
#
# Usage: schedule-wake.sh <task> <when> <what to do>
#   <when>  +<N>m / +<N>h from now, or a UTC time like 2026-12-17T09:30:00Z
# Writes <tasks_root>/<task>/notes/wake-schedule.tsv (one line per wake-up).
set -euo pipefail

usage() { sed -n 2,9p "$0" >&2; exit 2; }
[ $# -ge 3 ] || usage
task="$1" when="$2"; shift 2
what="$*"
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib.sh"
validate_task_name "$task"
dir=$(task_dir "$task")
[ -d "$dir" ] || { echo "ERROR: no task dir $dir" >&2; exit 1; }

fmt_epoch() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2> /dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
case "$when" in
  +[0-9]*m) at=$(fmt_epoch $(($(date +%s) + $(printf '%s' "${when#+}" | tr -d m) * 60))) ;;
  +[0-9]*h) at=$(fmt_epoch $(($(date +%s) + $(printf '%s' "${when#+}" | tr -d h) * 3600))) ;;
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) at="$when" ;;
  *) usage ;;
esac
what=$(printf '%s' "$what" | tr '\t\n' '  ')
[ -n "$what" ] || usage
mkdir -p "$dir/notes"
printf '%s\t%s\n' "$at" "$what" >> "$dir/notes/wake-schedule.tsv"
echo "booked: $at  $what"
