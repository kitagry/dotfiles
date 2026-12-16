#!/usr/bin/env bash
# Starts a tab's agent in an already-open pane and waits until it's idle. Kept so
# existing allow rules and instructions keep working.
#
# - The coordinator (agent name "<task>-task") is always Claude.
# - Any other tab is an implementer: it goes to start-agent.sh without --agent, so
#   the agent is the one recorded in TASK.md, else what agent-usage.py pick says
#   (codex while its share and limits allow). A coordinator that still calls this
#   script for a repo tab therefore gets the pick too. Claude-only args after `--`
#   (--model sonnet) are dropped when that is not Claude. --continue of an
#   unrecorded pane stays Claude (the session is whatever ran there).
#   For work that must stay on Claude (prod, secrets, a Claude-only skill) call
#   start-agent.sh --agent claude.
#
# Usage: start-claude-agent.sh <pane_id> <agent_name> [--continue] [-- <claude args>...]
#   Do not pass --mcp-config/--settings after `--` (the fish claude wrapper
#   injects them; see start-agent.sh).
set -uo pipefail

if [ $# -lt 2 ]; then
  echo "usage: $0 <pane_id> <agent_name> [--continue] [-- <claude args>...]" >&2
  exit 2
fi

# Only the options before `--` are ours; an --agent here would contradict the name.
for a in "${@:3}"; do
  case "$a" in
    --) break ;;
    --agent)
      echo "ERROR: start-claude-agent.sh does not take --agent; use start-agent.sh --agent" >&2
      exit 2
      ;;
  esac
done

dir=$(dirname "${BASH_SOURCE[0]}")
case "$2" in
  *-task) exec "$dir/start-agent.sh" "$1" "$2" --agent claude "${@:3}" ;;
  *) HERDR_CLAUDE_ARGS_ONLY=1 exec "$dir/start-agent.sh" "$1" "$2" "${@:3}" ;;
esac
