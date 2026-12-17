#!/usr/bin/env bash
# Common watch check (run by watch-tick.sh in every task, cwd = the task dir): prints the wake-ups the
# coordinator booked with schedule-wake.sh once their time has passed, then moves them to
# notes/wake-schedule.done.tsv. This replaces a one-shot CronCreate / ScheduleWakeup, which only a Claude
# session has and which dies with it. The tick is every 30 minutes, so a wake-up is late by up to that.
# File: notes/wake-schedule.tsv, one "<UTC ISO time>\t<what to do>" per line. The text comes from the
# coordinator itself. Exit 0 without output when nothing is due. bash 3.2 (launchd starts /bin/bash).
set -uo pipefail

sched=notes/wake-schedule.tsv
done_file=notes/wake-schedule.done.tsv
[ -s "$sched" ] || exit 0
# schedule-wake.sh appends under this lock; without it a line booked while we rewrite the file is lost.
lock=notes/.wake-lock
got=0
for _ in $(seq 1 50); do
  if mkdir "$lock" 2> /dev/null; then got=1; break; fi
  [ -n "$(find "$lock" -maxdepth 0 -mmin +2 2> /dev/null)" ] && rm -rf "$lock"
  sleep 0.1
done
[ "$got" -eq 1 ] || exit 0  # next tick retries
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
keep=$(mktemp)
trap 'rm -f "$keep"; rmdir "$lock" 2> /dev/null' EXIT
while IFS=$'\t' read -r due what || [ -n "$due" ]; do
  [ -n "$due" ] || continue
  if [[ "$due" < "$now" || "$due" == "$now" ]]; then
    echo "予約した起こし (${due}): ${what}"
    printf '%s\t%s\n' "$due" "$what" >> "$done_file"
  else
    printf '%s\t%s\n' "$due" "$what" >> "$keep"
  fi
done < "$sched"
mv "$keep" "$sched"
