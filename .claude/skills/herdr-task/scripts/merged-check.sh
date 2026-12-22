#!/usr/bin/env bash
# Tells whether a task worktree can be removed without losing work.
#
# Usage: merged-check.sh <worktree-path>
# Prints "OK <reason>" (exit 0) or "NG <reason>" (exit 1).
#
# task-status.sh reports squash-merged branches as "unpushed" because the local commits never reach the
# default branch by hash. Here a branch counts as safe when it is clean and its PR is closed, or merged
# with nothing added after the PR's last head. A PR is found by branch name, or, when the branch was
# renamed, by the head commit (a merged PR whose head is this commit). An open PR on the branch wins over
# any closed or merged one.
set -uo pipefail

wt="${1:?usage: merged-check.sh <worktree-path>}"
cd "$wt" 2> /dev/null || { echo "NG no such dir"; exit 1; }
[ -z "$(git status --porcelain 2> /dev/null)" ] || { echo "NG uncommitted changes"; exit 1; }

branch=$(git branch --show-current)
[ -n "$branch" ] || { echo "NG detached HEAD"; exit 1; }
git fetch -q origin 2> /dev/null
def=$(git symbolic-ref --short refs/remotes/origin/HEAD 2> /dev/null) || def=origin/main

url=$(git remote get-url origin)
nwo=$(printf '%s' "$url" | sed -E 's#.*github.com[:/]##; s#\.git$##')
head=$(git rev-parse HEAD)
state=$(gh pr list --repo "$nwo" --head "$branch" --state all --json state,updatedAt,headRefOid \
  -q '(map(select(.state == "OPEN"))[0] // (sort_by(.updatedAt) | last)) | if . == null then "NONE" else "\(.state) \(.headRefOid)" end' 2> /dev/null)
if [ -z "$state" ] || [ "${state%% *}" = NONE ]; then
  # Renamed branch: a merged PR that ended at this very commit.
  by_sha=$(gh api "repos/$nwo/commits/$head/pulls" -q '[.[] | select(.merged_at != null)] | length' 2> /dev/null || echo 0)
  [ "${by_sha:-0}" -gt 0 ] && state="MERGED $head" || state="NONE -"
fi
pr_head=${state#* }
state=${state%% *}

ahead=$(git rev-list --count "$def..HEAD" 2> /dev/null || echo 0)
if [ "$ahead" = 0 ]; then
  echo "OK nothing ahead of $def (PR: $state)"; exit 0
fi

case "$state" in
  CLOSED) echo "OK PR closed (not merged); $ahead local commit(s) kept on branch $branch"; exit 0 ;;
  MERGED) ;;
  *) echo "NG PR $state with $ahead unmerged commit(s)"; exit 1 ;;
esac

# Commits made after the PR was merged never reached the default branch, even though the PR is MERGED.
if [ "$head" = "$pr_head" ]; then
  echo "OK PR merged at this HEAD"; exit 0
fi
base=$(git merge-base HEAD "$def")
diffs=0
while IFS= read -r f; do
  if ! git diff --quiet HEAD "$def" -- "$f" 2> /dev/null; then diffs=$((diffs + 1)); fi
done < <(git diff --name-only "$base" HEAD)
if [ "$diffs" = 0 ]; then
  echo "OK PR merged; all touched files match $def"; exit 0
fi
echo "NG PR merged, but HEAD is not the PR head and $diffs touched file(s) differ from $def (commits after merge?)"
exit 1
