#!/usr/bin/env bash
# Moves a task's coordinator (the agent in the "task" tab) between Claude and codex when it is idle:
# records the choice in <tasks_root>/<task>/.coordinator-agent (codex or claude; no file = the machine default, coordinator_agent= in the herdr-task config), exits the agent, starts the new one
# in the same pane (start-claude-agent.sh reads the record) and tells a new codex coordinator its
# role. TASK.md, ACTIONS.md and notes/ stay; the conversation does not carry over, so check that
# TASK.md holds the decisions first.
#
# Usage: switch-coordinator.sh <task> [--agent codex|claude]     (default codex)
#   --agent claude moves back (resumes the Claude's last session of the task dir with --continue).
#
# Exit: 0 switched / 2 usage, or no coordinator pane / 3 already that agent / 4 not idle /
# 1 the old agent would not exit, or the new one did not start (the record is put back).
set -uo pipefail

usage() { sed -n 2,12p "$0" >&2; exit 2; }
[ $# -ge 1 ] || usage
task="$1"; shift
target=""
while [ $# -gt 0 ]; do
  case "$1" in
    --agent) [ $# -ge 2 ] && [ -n "$2" ] || usage; target="$2"; shift 2 ;;
    *) usage ;;
  esac
done

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib.sh"
validate_task_name "$task"
if [ -z "$target" ]; then
  target=codex
  if codex_primary; then target=$(pick_agent) || exit 3; fi
fi
case "$target" in codex | claude) ;; *) usage ;; esac

pane=$(task_pane "$task")
if [ -z "$pane" ]; then
  echo "ERROR: no 'task' tab in workspace '$task'" >&2
  exit 2
fi
name="$task-task"
if ! [[ "$name" =~ ^[a-z][a-z0-9_-]{0,31}$ ]]; then
  echo "ERROR: coordinator name '$name' is not a valid herdr agent name; nothing changed" >&2
  exit 2
fi
info=$(pane_agent "$pane")
cur=$(printf '%s' "$info" | jq -r '.agent // empty')
status=$(printf '%s' "$info" | jq -r '.agent_status // empty')
if [ "$cur" = "$target" ]; then
  echo "already $target; nothing changed" >&2
  exit 3
fi
case "$status" in
  idle | done) ;;
  *) echo "NOT SWITCHED: the coordinator is '${status:-no agent}', not idle; try again at a break" >&2; exit 4 ;;
esac

if [ "$target" = codex ] && ! command -v codex > /dev/null 2>&1; then
  echo "ERROR: codex is not installed on this machine; nothing changed" >&2
  exit 2
fi
prev=$(tr -d '[:space:]' < "$(tasks_root)/$task/.coordinator-agent" 2> /dev/null || true)  # raw record, "" = none
set_coordinator_agent "$task" "$target"
restore() { set_coordinator_agent "$task" "$prev"; }

herdr pane send-text "$pane" "/exit" > /dev/null 2>&1
herdr agent send-keys "$pane" enter > /dev/null 2>&1
gone=0
for _ in $(seq 1 "${SWITCH_EXIT_WAIT:-60}"); do
  # A failed list must not read as "gone": the new agent would be typed into the old one.
  list=$(herdr agent list 2> /dev/null) || { sleep 1; continue; }
  here=$(printf '%s' "$list" | jq -c --arg p "$pane" '.result.agents[]? | select(.pane_id == $p)' 2> /dev/null) || { sleep 1; continue; }
  [ -z "$here" ] && gone=1 && break
  sleep 1
done
if [ "$gone" -ne 1 ]; then
  restore
  echo "ERROR: the $cur in $pane did not exit; left as it was" >&2
  exit 1
fi

cont=()
[ "$target" = claude ] && cont=(--continue)
if ! HERDR_COORDINATOR_SELECTED="$target" "$script_dir/start-claude-agent.sh" "$pane" "$name" ${cont[@]+"${cont[@]}"}; then
  if [ -n "$(pane_agent "$pane")" ]; then
    echo "ERROR: $target is running in $pane but did not reach idle; the record stays $target. Check the pane" >&2
    exit 1
  fi
  restore
  echo "ERROR: $target did not start in $pane; the pane is at a shell now. Start it with start-claude-agent.sh $pane $name" >&2
  exit 1
fi

if [ "$target" = codex ]; then
  "$script_dir/send-instruction.sh" "$pane" "$(coordinator_role_prompt "$task") (Claude から切り替えた。以前の会話は引き継がれていない)" \
    || echo "WARN: switched, but the role instruction was not delivered; send it with send-instruction.sh" >&2
fi
echo "switched: $name $cur -> $target (recorded in $task/.coordinator-agent)"
