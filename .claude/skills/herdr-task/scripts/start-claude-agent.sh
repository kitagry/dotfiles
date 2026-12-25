#!/usr/bin/env bash
# Starts a tab's agent in an already-open pane and waits until it's idle. Kept so
# existing allow rules and instructions keep working.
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
      if codex_primary; then
        if [ "${HERDR_COORDINATOR_SELECTED:-}" != codex ]; then
          pick_agent >/dev/null || exit 3
        fi
        if [ "$(coordinator_record "${2%-task}")" != codex ]; then cont=(); fi
      fi
      exec "$dir/start-agent.sh" "$1" "$2" --agent codex ${cont[@]+"${cont[@]}"} -- --cd "$expected" --disable shell_snapshot --add-dir "$(tasks_root)"
    fi
    exec "$dir/start-agent.sh" "$1" "$2" --agent claude "${@:3}"
    ;;
  *) HERDR_CLAUDE_ARGS_ONLY=1 exec "$dir/start-agent.sh" "$1" "$2" "${@:3}" ;;
esac
