#!/usr/bin/env bash
# Creates a task directory (~/tasks/<task>) with TASK.md and ACTIONS.md
# skeletons and a herdr workspace labeled <task> whose first tab ("task") sits
# at the task directory and runs the coordinator (Claude or codex, agent name <task>-task)
# in its left pane. The right pane shows ACTIONS.md (actions-view.sh, which runs
# yourturn when installed), the list of things waiting on a human, since humans
# cannot keep up with the chat.
# Repos are added later as tabs with task-add-repo.sh.
#
# Usage: task-create.sh <task> [--coordinator codex|claude]
#   Use the machine default or opt into usage-based selection with new_coordinator_agent=pick
#   unless --coordinator says otherwise (recorded in <task>/.coordinator-agent). Keep claude for a
#   coordinator that needs CronCreate / ScheduleWakeup / Monitor, or that handles prod.
#
# On success, prints to stdout (eval-able):
#   WS_ID='...'
#   PANE_ID='...'   (root pane of the "task" tab, for the coordinator Claude)
#   TASK_DIR='...'
#
# Never pass --focus: creation must not steal the caller's screen.
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "usage: $0 <task> [--coordinator codex|claude]" >&2
  exit 2
fi

task="$1"
shift
coordinator=""
while [ $# -gt 0 ]; do
  case "$1" in
    --coordinator)
      [ $# -ge 2 ] && { [ "$2" = codex ] || [ "$2" = claude ]; } || { echo "usage: $0 <task> [--coordinator codex|claude]" >&2; exit 2; }
      coordinator="$2"; shift 2 ;;
    *) echo "usage: $0 <task> [--coordinator codex|claude]" >&2; exit 2 ;;
  esac
done
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
validate_task_name "$task"

dir=$(task_dir "$task")

# Trusting the tasks root once covers every task dir and worktree under it, so
# Claude never stops at the trust dialog when started in a tab.
root=$(tasks_root)
if ! is_trusted "$root"; then
  echo "ERROR: $root is not trusted by Claude Code. Trust it once by running:" >&2
  echo "  mkdir -p $root && cd $root && claude   (choose 'Yes, I trust this folder', then exit)" >&2
  exit 1
fi

# Refuse to reuse: a half-matching existing task would silently mix two tasks'
# worktrees and TASK.md.
if [ -e "$dir" ]; then
  echo "ERROR: $dir already exists" >&2
  exit 1
fi
if [ -n "$(find_task_workspace "$task")" ]; then
  echo "ERROR: a herdr workspace labeled '$task' already exists" >&2
  exit 1
fi

coordinator=$(new_coordinator_agent "$coordinator") || exit 3
mkdir -p "$dir"
cat > "$dir/TASK.md" <<EOF
# $task
created: $(date +%F)

## Goal

## Milestones
<!-- - [ ] M1 Describe the completion criterion -->

## Repos
<!-- task-add-repo.sh appends here -->

## Decisions
<!-- cross-repo interfaces (command names, API shapes, ...) agreed for this task -->

## Merge order

## Notes

## Done
<!-- task-remove-repo.sh moves finished tabs here -->
EOF
cat > "$dir/ACTIONS.md" <<EOF
# $task 要対応 (コーディネーターが更新)

各項目: - **<🔴/🟠/🟢/⏳/✅> <番号> [M1] <〜してよい? / A・B・C のどれ? / (作業) 〜してください>**
その下に字下げして背景・選択肢・期限・URL。返事は「1 OK」「2 A」のように番号で。

(現在なし)
EOF

json=$(herdr workspace create --cwd "$dir" --label "$task" \
  --env "HERDR_TASK=$task" --env "HERDR_TASK_DIR=$dir" --no-focus)

ws_id=$(printf '%s' "$json" | jq -r '.result.workspace.workspace_id')
pane_id=$(printf '%s' "$json" | jq -r '.result.root_pane.pane_id')
tab_id=$(printf '%s' "$json" | jq -r '.result.tab.tab_id')

if [ -z "$ws_id" ] || [ "$ws_id" = "null" ] || [ -z "$pane_id" ] || [ "$pane_id" = "null" ]; then
  echo "ERROR: herdr workspace create did not return workspace_id/root_pane.pane_id" >&2
  echo "$json" >&2
  exit 1
fi

herdr tab rename "$tab_id" task > /dev/null

# Split before starting the coordinator so Claude starts at its final width.
# --ratio is the share of the original (left) pane. ACTIONS.md is relative to
# the pane's --cwd. Display-only, so a failure is not fatal.
# stderr is not captured: herdr may log there even on success, which would
# break the jq parse.
view_script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/actions-view.sh"
# Single-quoted for the pane's fish shell, which does not read bash's %q;
# inside fish single quotes only \ and ' need escaping.
view_quoted=${view_script//\\/\\\\}
view_quoted=${view_quoted//\'/\\\'}
view_cmd="'$view_quoted' ACTIONS.md"
# install.sh symlinks file by file, so a newly added script is missing under
# ~/.claude until it is re-run. Skip the split rather than leave a pane showing
# "Unknown command".
if [ ! -x "$view_script" ]; then
  echo "WARN: $view_script is missing or not executable; no ACTIONS.md pane (re-run install.sh)" >&2
elif ! view_json=$(herdr pane split "$pane_id" --direction right --ratio 0.65 \
  --cwd "$dir" --env HERDR_ACTIONS_CREATING=1 --no-focus) \
  || ! view_pane=$(printf '%s' "$view_json" | jq -er '.result.pane.pane_id // empty' 2>/dev/null); then
  echo "WARN: failed to split the task tab for the ACTIONS.md pane: ${view_json:-}" >&2
else
  # The label lets task_pane tell this pane from the coordinator's without
  # relying on list order or on Claude currently running.
  herdr pane rename "$view_pane" "$ACTIONS_PANE_LABEL" > /dev/null \
    || echo "WARN: failed to label the ACTIONS.md pane $view_pane" >&2
  # herdr can exit 0 with an .error body (see start-claude-agent.sh), so the
  # exit code alone does not tell whether the command was sent.
  if ! run_json=$(herdr pane run "$view_pane" "$view_cmd") \
    || printf '%s' "$run_json" | jq -e '.error' > /dev/null 2>&1; then
    echo "WARN: failed to start actions-view.sh in pane $view_pane: ${run_json:-}" >&2
    # An idle shell pane next to the coordinator only looks like the
    # ACTIONS.md view.
    herdr pane close "$view_pane" > /dev/null 2>&1 || true
  fi
fi

# Save the choice before launch so a retry never picks a different agent.
[ -z "$coordinator" ] || set_coordinator_agent "$task" "$coordinator"

# The task tab always has a coordinator: it is who the master Claude (and a
# human looking at the tab) talks to. stdout is reserved for the eval-able vars.
if ! HERDR_COORDINATOR_SELECTED="$coordinator" "$(dirname "${BASH_SOURCE[0]}")/start-claude-agent.sh" "$pane_id" "$task-task" >&2; then
  echo "WARN: coordinator did not start; run start-claude-agent.sh $pane_id $task-task" >&2
elif [ "$(coordinator_agent "$task")" = codex ]; then
  # A codex coordinator has not read SKILL.md: tell it its role (a Claude one gets it from the skill).
  "$(dirname "${BASH_SOURCE[0]}")/send-instruction.sh" "$pane_id" "$(coordinator_role_prompt "$task")" >&2 \
    || echo "WARN: the coordinator is up but did not take its role instruction; send it with send-instruction.sh" >&2
fi

printf "WS_ID=%q\n" "$ws_id"
printf "PANE_ID=%q\n" "$pane_id"
printf "TASK_DIR=%q\n" "$dir"
