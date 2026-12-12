#!/usr/bin/env bash
# Prints the current pane's task as "HERDR_TASK=<task>" and
# "HERDR_TASK_DIR=<dir>" lines, or nothing with exit 1 outside a task.
# The fish conf.d (herdr-task.fish) runs it at shell start-up to restore the
# two variables in panes that herdr respawned without them, so the rule lives
# in one place (lib.sh's current_task). Never writes to stderr.
set -uo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

task=$(current_task) || exit 1
# HERDR_TASK_DIR belongs to HERDR_TASK; without it, a leftover dir could name
# another task than the label just found.
dir=$(task_dir "$task")
if [ -n "${HERDR_TASK:-}" ] && [ -n "${HERDR_TASK_DIR:-}" ]; then
  dir=$HERDR_TASK_DIR
fi
printf 'HERDR_TASK=%s\n' "$task"
printf 'HERDR_TASK_DIR=%s\n' "$dir"
