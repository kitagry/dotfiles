#!/usr/bin/env bash
# Starts a tab's agent in an already-open pane and waits until it's idle. Kept so
# existing allow rules and instructions keep working.
#
# - The coordinator (agent name "<task>-task") is Claude, unless <task>/.coordinator-agent says codex
#   (switch-coordinator.sh writes it); then it starts as codex with the tasks root writable.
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
  *-task)
    source "$dir/lib.sh"
    if [ "$(coordinator_agent "${2%-task}")" = codex ]; then
      # Claude-only args after -- are dropped; only --continue carries over. The task dir is the
      # cwd, but ~/tasks/.inbox (reports to master) is above it.
      expected=$(task_dir "${2%-task}")
      actual=$(herdr pane get "$1" | jq -er '.result.pane | .foreground_cwd // .cwd // empty')
      if [ -z "$actual" ] || [ ! "$actual" -ef "$expected" ]; then
        echo "ERROR: coordinator $2 expects $expected, pane $1 is in ${actual:-unknown}" >&2
        exit 1
      fi
      cont=()
      for a in "${@:3}"; do [ "$a" = "--" ] && break; [ "$a" = "--continue" ] && cont=(--continue); done
      exec "$dir/start-agent.sh" "$1" "$2" --agent codex ${cont[@]+"${cont[@]}"} -- --cd "$expected" --disable shell_snapshot --add-dir "$(tasks_root)"
    fi
    exec "$dir/start-agent.sh" "$1" "$2" --agent claude "${@:3}"
    ;;
  *) HERDR_CLAUDE_ARGS_ONLY=1 exec "$dir/start-agent.sh" "$1" "$2" "${@:3}" ;;
esac
