#!/usr/bin/env bash
# Opens an existing directory (a repo checkout, a linked worktree made elsewhere,
# any work dir) as a tab of the task, without moving it.
#
# Usage: task-adopt.sh <task> <path> [label] [--agent A]
#   [label]  tab label. Default: basename of <path>
#   --agent  the agent the tab will run (claude, codex, agy, sub, or auto; default auto =
#            agent-usage.py pick, never agy), recorded
#            on the TASK.md line like task-add-repo.sh does. For agy the path
#            is also added to agy's trusted folders (see agy_trust_path).
#
# Moving would be tidier, but Claude Code keys session history by cwd, so a moved
# directory loses `claude --continue`. Adopted paths are recorded in
# <task_dir>/.adopted; task-close.sh leaves them in place.
#
# On success, prints to stdout (eval-able):
#   TAB_ID='...'  PANE_ID='...'
set -euo pipefail

usage() {
  echo "usage: $0 <task> <path> [label] [--agent A]" >&2
  exit 2
}
[ $# -ge 2 ] || usage

task="$1"
src="$2"
shift 2
want_label=""
agent=""
while [ $# -gt 0 ]; do
  case "$1" in
    --agent) [ $# -ge 2 ] || usage; agent="$2"; shift 2 ;;
    -*) usage ;;
    *) [ -z "$want_label" ] || usage; want_label="$1"; shift ;;
  esac
done
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
validate_task_name "$task"
agent_note=""
# No --agent means auto: agent-usage.py pick. A claude result is not recorded (no note = claude).
agent=$(resolve_agent "${agent:-auto}") || exit 2
[ "$agent" = claude ] || agent_note=", agent: $agent"
# Before anything is changed: TASK.md is edited with htask at the end.
require_htask || exit 1

if [ ! -d "$src" ]; then
  echo "ERROR: $src is not a directory" >&2
  exit 1
fi
path=$(realpath "$src")
label="${want_label:-$(basename "$path")}"

dir=$(task_dir "$task")
if [ ! -d "$dir" ]; then
  echo "ERROR: $dir does not exist; run task-create.sh first" >&2
  exit 1
fi
ws_id=$(find_task_workspace "$task")
if [ -z "$ws_id" ]; then
  echo "ERROR: no herdr workspace labeled '$task'" >&2
  exit 1
fi
if [ -f "$dir/.adopted" ] && cut -f2 "$dir/.adopted" | grep -qxF -- "$path"; then
  echo "ERROR: $path is already adopted by $task" >&2
  exit 1
fi
if label_taken "$dir" "$ws_id" "$label"; then
  echo "ERROR: label '$label' is already used in $task" >&2
  exit 1
fi

# Outside the trusted tasks root, an untrusted path would stop Claude at the
# trust dialog; say so now rather than when the agent is started.
if ! is_trusted "$path"; then
  echo "ERROR: $path is not trusted by Claude Code." >&2
  echo "  Review its .claude/ and .mcp.json, then trust it once: cd $path && claude" >&2
  exit 1
fi

json=$(herdr tab create --workspace "$ws_id" --cwd "$path" --label "$label" \
  --env "HERDR_TASK=$task" --env "HERDR_TASK_DIR=$dir" --no-focus)
tab_id=$(printf '%s' "$json" | jq -r '.result.tab.tab_id')
pane_id=$(printf '%s' "$json" | jq -r '.result.root_pane.pane_id')

if [ -z "$tab_id" ] || [ "$tab_id" = "null" ] || [ -z "$pane_id" ] || [ "$pane_id" = "null" ]; then
  echo "ERROR: herdr tab create did not return tab_id/root_pane.pane_id" >&2
  echo "$json" >&2
  exit 1
fi

printf '%s\t%s\n' "$label" "$path" >> "$dir/.adopted"

# The human accepted Claude's trust as enough for agy too, but not when it
# comes only from the tasks root (see agy_trust_allowed).
if [ "$agent" = agy ]; then
  agy_trust_if_allowed "$path"
fi

if [ -f "$dir/TASK.md" ]; then
  branch=$(git -C "$path" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "-")
  append_repo_line "$dir/TASK.md" "- \`$label\`: $path (adopted, branch: \`$branch\`$agent_note)"
fi

report_repos "$ws_id"

printf "TAB_ID=%q\n" "$tab_id"
printf "AGENT=%q\n" "$agent"
printf "PANE_ID=%q\n" "$pane_id"
