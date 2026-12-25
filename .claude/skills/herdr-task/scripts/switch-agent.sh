#!/usr/bin/env bash
# Moves an IDLE repo tab from Claude to the pick (codex) before it gets new work, so the new
# implementation does not spend Claude's quota: exits the Claude, records the new agent in
# TASK.md and starts it in the same pane. The worktree keeps its files; the conversation does not
# carry over, so the new instruction must be complete. A tab that is working or waiting on a
# prompt is left alone (exit 4).
#
# Usage: switch-agent.sh <pane_id> <agent_name> [--agent codex|agy|sub|auto] [-- <agent args>...]
#   <agent_name> must match [a-z][a-z0-9_-]{0,31} (herdr's rule); reuse the Claude's own name.
#   --agent  the agent to move to (default auto = agent-usage.py pick). When that is claude
#            (limit, share, no sub agent) nothing is changed (exit 3).
#   Everything after `--` goes to the new agent (see start-agent.sh).
# NOT for: the coordinator (cwd = the task dir), work on prod / secrets / a Claude-only skill
# (leave those tabs on Claude: do not call this). Send the new instruction afterwards with
# send-instruction.sh.
#
# Exit: 0 switched / 2 usage or a pane that is not a recorded repo tab / 3 the pick is claude, or
# the tab already runs that agent (nothing changed) / 4 the tab is not idle / 1 the Claude would
# not exit, or the new agent did not start (the TASK.md record is put back).
set -uo pipefail

usage() { sed -n 2,19p "$0" >&2; exit 2; }
[ $# -ge 2 ] || usage
pane="$1" name="$2"; shift 2
agent=auto
extra=()
while [ $# -gt 0 ]; do
  case "$1" in
    --agent) [ $# -ge 2 ] || usage; agent="$2"; shift 2 ;;
    --) shift; extra=("$@"); break ;;
    *) usage ;;
  esac
done

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# herdr rejects other names only after the Claude has been exited, which would leave the pane at a
# shell, so check it first. A live Claude's own name (herdr agent list) is a valid choice.
if ! [[ "$name" =~ ^[a-z][a-z0-9_-]{0,31}$ ]]; then
  echo "ERROR: agent name '$name' is invalid: lowercase letters, digits, '-' or '_', start with a letter, at most 32 characters (nothing changed)" >&2
  exit 2
fi
source "$script_dir/lib.sh"

cwd=$(herdr pane get "$pane" 2> /dev/null | jq -r '.result.pane.cwd // empty' 2> /dev/null)
cur=$(recorded_agent "$cwd")
rel=${cwd#"$(tasks_root)"/}
if [ -z "$cwd" ] || [ -z "$cur" ] || { [ "$cwd" != "$rel" ] && [ "$rel" = "${rel%%/*}" ]; }; then
  echo "ERROR: $pane is not a recorded repo tab (the coordinator and unknown panes are never switched)" >&2
  exit 2
fi
agent=$(resolve_agent "$agent") || exit 2
if [ "$agent" = claude ]; then
  echo "stays on claude: the pick says claude; nothing changed" >&2
  exit 3
fi
if [ "$cur" = "$agent" ]; then
  echo "already $agent; nothing changed" >&2
  exit 3
fi
info=$(pane_agent "$pane")
status=$(printf '%s' "$info" | jq -r '.agent_status // empty')
case "$status" in
  idle | done) ;;
  *) echo "NOT SWITCHED: $name is '${status:-no agent}', not idle; leave it on $cur" >&2; exit 4 ;;
esac
if [ "$(printf '%s' "$info" | jq -r '.agent // empty')" != claude ]; then
  echo "ERROR: the agent in $pane is not claude; nothing to switch" >&2
  exit 2
fi

if ! set_recorded_agent "$cwd" "$agent"; then
  echo "ERROR: no TASK.md line for $cwd" >&2
  exit 2
fi
restore() { set_recorded_agent "$cwd" "$cur" > /dev/null 2>&1; }

# send-keys takes key names only, so the text goes by send-text (checked live on herdr 0.9.x).
herdr pane send-text "$pane" "/exit" > /dev/null 2>&1
herdr agent send-keys "$pane" enter > /dev/null 2>&1
gone=0
# A Claude with background tasks asks 'Exit and stop tasks?' (Enter takes the default) and can need
# well over 20 seconds to go, so wait up to a minute.
for _ in $(seq 1 60); do
  # A failed `herdr agent list` must not read as "the agent is gone": codex would then be typed
  # into the Claude that is still running.
  list=$(herdr agent list 2> /dev/null) || { sleep 1; continue; }
  here=$(printf '%s' "$list" | jq -c --arg p "$pane" '.result.agents[]? | select(.pane_id == $p)' 2> /dev/null) || { sleep 1; continue; }
  [ -z "$here" ] && gone=1 && break
  sleep 1
done
if [ "$gone" -ne 1 ]; then
  restore
  echo "ERROR: the claude in $pane did not exit; left as it was" >&2
  exit 1
fi

if ! "$script_dir/start-agent.sh" "$pane" "$name" --agent "$agent" ${extra[@]+-- "${extra[@]}"}; then
  # start-agent.sh also fails when the agent runs but is not idle yet (slow start, a dialog):
  # then the record must stay, or TASK.md says claude over a running $agent.
  if [ -n "$(pane_agent "$pane")" ]; then
    echo "ERROR: $agent is running in $pane but did not reach idle (see above); the TASK.md record stays $agent. Check the pane" >&2
    exit 1
  fi
  restore
  if codex_primary; then
    echo "ERROR: $agent did not start in $pane; report the failure before retrying" >&2
  else
    echo "ERROR: $agent did not start in $pane; the pane is at a shell now. Start it with start-agent.sh --agent claude --continue" >&2
  fi
  exit 1
fi
echo "switched: $name claude -> $agent (recorded in TASK.md). Send the complete instruction now (the conversation did not carry over)"
