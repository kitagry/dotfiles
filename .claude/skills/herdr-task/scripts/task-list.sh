#!/usr/bin/env bash
# Lists the open tasks for the master Claude: one TSV line per task.
#   <task>  <workspace_id>  coordinator=<agent_status|none>  <repo tabs>  [blocked=<label>,...]
# The last field lists the repo tabs whose agent waits on a prompt (an approval
# or a trust dialog); it is left out when there are none. Sub agents (codex,
# agy) stop on approvals more often, and nobody sees it otherwise.
#
# Usage: task-list.sh
#
# A task is a directory under the tasks root with a herdr workspace of the
# same label; _archive and directories without a workspace are skipped.
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

root=$(tasks_root)
[ -d "$root" ] || exit 0

workspaces=$(herdr workspace list)
agents=$(herdr agent list)

for d in "$root"/*/; do
  task=$(basename "$d")
  [ "$task" = "_archive" ] && continue
  ws=$(printf '%s' "$workspaces" | jq -c --arg l "$task" '.result.workspaces[] | select(.label == $l)' | head -1)
  [ -n "$ws" ] || continue
  ws_id=$(printf '%s' "$ws" | jq -r '.workspace_id')
  pane=$(task_pane "$task")
  status=$(printf '%s' "$agents" | jq -r --arg p "$pane" '[.result.agents[] | select(.pane_id == $p)][0].agent_status // "none"')
  repos=$(printf '%s' "$ws" | jq -r '.tokens.repos // ""')
  blocked=$(herdr tab list --workspace "$ws_id" | jq -r --argjson agents "$agents" '
    [.result.tabs[] | select(.label != "task") | . as $t
      | select(any($agents.result.agents[]; .tab_id == $t.tab_id and .agent_status == "blocked"))
      | .label] | join(",")') || blocked="" # a workspace closed mid-listing must not hide the other tasks
  printf '%s\t%s\tcoordinator=%s\t%s%s\n' "$task" "$ws_id" "$status" "$repos" "${blocked:+$'\t'blocked=$blocked}"
done
