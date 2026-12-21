#!/usr/bin/env bash
# Reports upward from inside a task: a repo tab's Claude reports to the task's
# coordinator, and the coordinator (tab "task") reports to the master Claude.
#
# The master is not typed into: it is the session the human talks to, and a
# message landing there would interrupt them mid-typing. Coordinator reports
# go to <tasks_root>/.inbox instead (one line each), which the master reads on
# its periodic check.
#
# Usage: task-report.sh <message>
#   Run from a pane of a task. The task is HERDR_TASK, or the workspace label
#   when herdr restored the session without it (lib.sh's current_task).
#   The message is prefixed with "[<tab label>]" (or "[<task>]" from the
#   coordinator) so the receiver knows who is talking.
#
# Delivery does not wait for a reply. If the receiver is mid-turn the message
# is queued; if it is blocked on a prompt, nothing is sent (typing would answer
# the prompt) and this exits 4 so the caller can retry on its next check.
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "usage: $0 <message>" >&2
  exit 2
fi

script_dir=$(dirname "${BASH_SOURCE[0]}")
source "$script_dir/lib.sh"
inbox="$(tasks_root)/.inbox"

message="$1"
# Codex shell snapshots can carry another pane's HERDR_* values after restore.
# A missing or shared thread is ambiguous, so never route it by those values.
if [ -n "${CODEX_THREAD_ID:-}" ]; then
  if ! live=$(herdr agent list | jq -ce --arg id "$CODEX_THREAD_ID" '
    [.result.agents[] | select(.agent == "codex" and .agent_session.value == $id)]
    | select(length == 1) | .[0] | select(.pane_id and .workspace_id)'); then
    echo "NOT SENT: could not identify a unique live Codex pane for this thread" >&2
    exit 1
  fi
  HERDR_PANE_ID=$(jq -r .pane_id <<< "$live")
  HERDR_WORKSPACE_ID=$(jq -r .workspace_id <<< "$live")
  unset HERDR_TASK HERDR_TASK_DIR
fi
: "${HERDR_PANE_ID:?not inside a herdr pane}"
if ! task=$(current_task); then
  echo "ERROR: not inside a task pane (HERDR_TASK is unset and the workspace is not a task)" >&2
  exit 1
fi

coordinator=$(task_pane "$task")
if [ "$HERDR_PANE_ID" = "$coordinator" ]; then
  if [ -n "${CODEX_THREAD_ID:-}" ]; then
    cwd=$(jq -r '.cwd // empty' <<< "$live")
    if [ -z "$cwd" ] || [ ! "$cwd" -ef "$(task_dir "$task")" ]; then
      echo "NOT SENT: coordinator directory does not match workspace $task" >&2
      exit 1
    fi
  fi
  # Newlines would break the one-line-per-report format.
  printf '%s\t%s\t%s\n' "$(date '+%F %T')" "$task" "$(printf '%s' "$message" | tr '\n' ' ')" >> "$inbox"
  # Reach existing coordinators without injecting a new prompt into their panes.
  echo '承認済みの範囲は返答を待たず次工程へ。判断が要る部分だけ止め、master への相談は冒頭に [consult]。' >&2 || true
  exit 0
else
  target="$coordinator"
  from=$(pane_tab_label "$HERDR_WORKSPACE_ID" "$HERDR_PANE_ID")
fi

if [ -z "$target" ] || [ -z "$(pane_agent "$target")" ]; then
  echo "ERROR: no agent to report to (pane '${target:-?}')" >&2
  exit 1
fi

status=$(pane_agent "$target" | jq -r '.agent_status')
case "$status" in
  blocked)
    echo "NOT SENT: $target is blocked on a prompt; retry on the next check" >&2
    exit 4
    ;;
  working)
    if pane_org_dialog "$target"; then
      printf '%s\t%s\t%s\n' "$(date '+%F %T')" "$task" "[$from] $(printf '%s' "$message" | tr '\n' ' ')" >> "$inbox"
      echo "NOTE: the coordinator's tab shows an organization dialog; the report went to $inbox" >&2
      exit 0
    fi
    herdr agent prompt "$target" "[$from] $message" > /dev/null
    ;;
  *)
    rc=0
    "$script_dir/send-instruction.sh" "$target" "[$from] $message" || rc=$?
    if [ "$rc" -eq 5 ]; then
      # The coordinator's tab waits on the organization dialog: keep the report in the inbox
      # for master instead of losing it.
      printf '%s\t%s\t%s\n' "$(date '+%F %T')" "$task" "[$from] $(printf '%s' "$message" | tr '\n' ' ')" >> "$inbox"
      echo "NOTE: the coordinator's tab shows an organization dialog; the report went to $inbox" >&2
      exit 0
    fi
    exit "$rc"
    ;;
esac
