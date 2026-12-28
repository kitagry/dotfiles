#!/usr/bin/env bash
# Finds the hand-written PR watches in tasks' watch.d (they call gh pr / the pulls API) that the common
# watch.common.d/pr-status.sh now covers, so the same change is not announced twice.
# pr-status.sh watches a task's worktree branches and PRs whose number is in the task's TASK.md / ACTIONS.md
# (not every PR of the author), so each line also prints the PR numbers the script polled: make sure each is
# a worktree branch or written there as owner/repo#N, or it goes unwatched once the script is moved.
#
# Usage: pr-watch-migrate.sh [--apply] [task...]
#   Without --apply it only lists them. With --apply each script moves to <task>/watch.d/_off/ (watch-tick.sh
#   only runs watch.d/*.sh, so _off/ is ignored) and the state dir it used stays. Moving back restores it.
#   A script that also watches something other than PRs (deploys, logs, schedules) should be edited by hand
#   instead: the list marks such scripts "mixed" (they also contain a command other than gh pr / jq / date, or
#   look at PRs that pr-status.sh does not cover, such as review requests).
set -uo pipefail
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib.sh"
root=$(tasks_root)
apply=0
[ "${1:-}" = "--apply" ] && { apply=1; shift; }
tasks=("$@")
[ ${#tasks[@]} -gt 0 ] || { for d in "$root"/*/; do tasks+=("$(basename "$d")"); done; }

prs_of() { # <script>: " (PR numbers: 12 34)" or nothing
  local n
  n=$(grep -oE '(gh +pr +[a-z]+ +|/pulls/|pull_number[=: "]+)[0-9]+' "$1" | grep -oE '[0-9]+$' | sort -un | tr '\n' ' ')
  [ -z "$n" ] || printf ' (PR numbers: %s- name each in TASK.md/ACTIONS.md as owner/repo#N)' "$n"
}

for task in "${tasks[@]}"; do
  case "$task" in _* | .*) continue ;; esac
  for f in "$root/$task"/watch.d/*.sh; do
    [ -f "$f" ] || continue
    grep -qE 'gh +pr +(view|checks|list|status)|pull_request_read|/pulls/' "$f" || continue
    other=$(grep -vE '^\s*(#|$)' "$f" | grep -E 'kubectl|gcloud|curl|bq |psql|stern|argocd|docker|aws |gh +search|search_pull|review-requested|reviewRequested|gh +run|gh +api +(-X|--method)' | head -1)
    kind=pr-only
    [ -z "$other" ] || kind=mixed
    if [ "$apply" -eq 1 ] && [ "$kind" = pr-only ]; then
      mkdir -p "$root/$task/watch.d/_off" && mv "$f" "$root/$task/watch.d/_off/"
      echo "moved  $task/$(basename "$f")$(prs_of "$f")"
    else
      echo "$kind $task/$(basename "$f")$(prs_of "$f")"
    fi
  done
done
