#!/usr/bin/env bash
# Opens or closes a temporary Claude next to a sub agent's tab, so the
# coordinator can run /code-review high --fix on what codex / agy wrote (every
# PR gets one pass from Claude).
#
# Usage: review-pane.sh open <pane_id> <agent_name>
#          Splits <pane_id> to the right in its cwd and starts claude there as
#          "<agent_name>-review". Prints REVIEW_PANE_ID=<id> (eval-able).
#        review-pane.sh close <review_pane_id>
#          Closes the review pane (and the Claude in it).
set -uo pipefail

usage() {
  echo "usage: $0 open <pane_id> <agent_name> | close <review_pane_id>" >&2
  exit 2
}

script_dir=$(dirname "${BASH_SOURCE[0]}")

case "${1:-}" in
  open)
    [ $# -eq 3 ] || usage
    pane_id="$2"
    name="$3"
    cwd=$(herdr pane get "$pane_id" | jq -r '.result.pane.cwd // empty')
    if [ -z "$cwd" ]; then
      echo "ERROR: could not read the cwd of pane $pane_id" >&2
      exit 1
    fi
    env_args=()
    [ -n "${HERDR_TASK:-}" ] && env_args+=(--env "HERDR_TASK=$HERDR_TASK")
    [ -n "${HERDR_TASK_DIR:-}" ] && env_args+=(--env "HERDR_TASK_DIR=$HERDR_TASK_DIR")
    review=$(herdr pane split "$pane_id" --direction right --cwd "$cwd" ${env_args[@]+"${env_args[@]}"} --no-focus \
      | jq -r '.result.pane.pane_id // empty')
    if [ -z "$review" ]; then
      echo "ERROR: herdr pane split $pane_id did not return a pane" >&2
      exit 1
    fi
    if ! "$script_dir/start-agent.sh" "$review" "$name-review" --agent claude >&2; then
      herdr pane close "$review" > /dev/null 2>&1 || true
      exit 1
    fi
    printf 'REVIEW_PANE_ID=%q\n' "$review"
    ;;
  close)
    [ $# -eq 2 ] || usage
    herdr pane close "$2" > /dev/null
    ;;
  *) usage ;;
esac
