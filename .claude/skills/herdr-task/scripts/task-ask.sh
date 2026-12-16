#!/usr/bin/env bash
# Sends a message from the master Claude to a task's coordinator (the Claude in
# the "task" tab), waits for it to finish, and prints its reply.
#
# Usage: task-ask.sh <task> <message> [--timeout SEC] [--no-wait]
#   --timeout  how long to wait for the turn to finish (default 600)
#   --no-wait  only send; read the result later with task-reply.sh
#
# The message is prefixed with "[master]" so the coordinator can tell it from
# a human typing in the task tab directly.
#
# Replies sent from yourturn carry "(reply <key>)". Once such a message has
# reached the coordinator (with --no-wait too), each key is recorded as
# relayed with reply-state.sh, so yourturn can show that it was passed on.
#
# The reply is read from the Claude Code transcript rather than the screen:
# the pane only shows what fits and wraps long lines.
#
# Exit codes: 0 replied, 1 error, 3 still working at timeout (the message was
# delivered; check later with task-reply.sh), 4 blocked on a permission prompt
# or question in the task tab, 5 the task tab shows "This session belongs to another
# organization" (nothing sent; the human answers it in the pane, then ask again).
set -euo pipefail

usage() {
  echo "usage: $0 <task> <message> [--timeout SEC] [--no-wait]" >&2
  exit 2
}
[ $# -ge 2 ] || usage

task="$1"
message="$2"
shift 2
timeout=600
wait=1
while [ $# -gt 0 ]; do
  case "$1" in
    --timeout) timeout="${2:?}"; shift 2 ;;
    --no-wait) wait=0; shift ;;
    *) usage ;;
  esac
done

script_dir=$(dirname "${BASH_SOURCE[0]}")
source "$script_dir/lib.sh"
validate_task_name "$task"

pane=$(task_pane "$task")
if [ -z "$pane" ]; then
  echo "ERROR: no 'task' tab in workspace '$task'" >&2
  exit 1
fi
if pane_org_dialog "$pane"; then
  echo "ERROR: the coordinator's tab ($pane) shows 'This session belongs to another organization'; not sending (Enter would pick Exit). The human has to answer it in the pane" >&2
  exit 5
fi
agent=$(pane_agent "$pane")
if [ -z "$agent" ]; then
  echo "ERROR: no Claude in the task tab ($pane); start it with start-claude-agent.sh $pane $task-task" >&2
  exit 1
fi
status=$(printf '%s' "$agent" | jq -r '.agent_status')
if [ "$status" = "blocked" ]; then
  echo "ERROR: the coordinator is blocked on a prompt; answer it in the task tab first" >&2
  "$script_dir/read-pane.sh" "$pane" >&2
  exit 4
fi
# Claude queues input typed mid-turn, but then the wait below would return at
# the end of the current turn with the wrong reply.
if [ "$status" = "working" ] && [ "$wait" -eq 1 ]; then
  echo "ERROR: the coordinator is working; retry later, or pass --no-wait to queue the message" >&2
  exit 1
fi

transcript=$(pane_transcript "$pane")
before=0
if [ -n "$transcript" ]; then
  before=$(wc -l < "$transcript")
fi

if [ "$status" = "working" ]; then
  # Checked like send-instruction.sh does: an error can come back as JSON.
  if ! out=$(herdr agent prompt "$pane" "[master] $message" 2>&1) \
    || printf '%s' "$out" | jq -e '.error' > /dev/null 2>&1; then
    echo "ERROR: could not queue the message for the coordinator ($pane)" >&2
    echo "$out" >&2
    exit 1
  fi
else
  "$script_dir/send-instruction.sh" "$pane" "[master] $message"
fi

# Delivered, so the replies in it are relayed. A failure here only loses the
# status line in yourturn, so it must not fail the ask.
reply_keys=$(printf '%s' "$message" \
  | grep -oE '\(reply r-[0-9]{8}T[0-9]{6}-[0-9a-f]{4}\)' \
  | sed -E 's/^\(reply (.*)\)$/\1/' | sort -u || true)
for key in $reply_keys; do
  "$script_dir/reply-state.sh" "$key" relayed \
    || echo "WARN: could not record $key as relayed" >&2
done

[ "$wait" -eq 1 ] || exit 0

if ! herdr agent wait "$pane" --timeout "$((timeout * 1000))" > /dev/null 2>&1; then
  echo "STILL WORKING after ${timeout}s; check later with task-reply.sh $task" >&2
  exit 3
fi

# The session id can change mid-turn (e.g. /clear), so look it up again.
after=$(pane_transcript "$pane")
if [ "$after" != "$transcript" ]; then
  before=0
fi
if [ -n "$after" ]; then
  last_assistant_text "$after" "$before"
fi

if [ "$(pane_agent "$pane" | jq -r '.agent_status')" = "blocked" ]; then
  echo "BLOCKED: the coordinator is waiting on a prompt in the task tab ($pane)" >&2
  exit 4
fi
