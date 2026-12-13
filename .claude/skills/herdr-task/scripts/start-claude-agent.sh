#!/usr/bin/env bash
# Starts Claude Code in an already-open pane and waits until it's idle.
# Kept so existing allow rules and instructions keep working; it is
# start-agent.sh --agent claude, which holds the details.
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
      echo "ERROR: start-claude-agent.sh always starts claude; use start-agent.sh --agent" >&2
      exit 2
      ;;
  esac
done

exec "$(dirname "${BASH_SOURCE[0]}")/start-agent.sh" "$1" "$2" --agent claude "${@:3}"
