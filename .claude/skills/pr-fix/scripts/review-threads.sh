#!/usr/bin/env bash
# Read-only list of a PR's review threads with their resolution state, which `gh pr view` cannot show.
# The GraphQL query is fixed here; the arguments are validated, so nothing else can be sent.
#
# Usage: review-threads.sh <owner/repo> <pr-number> [--state unresolved|resolved|all] [--body-chars N] [--max-threads N]
#   default: --state unresolved --body-chars 600 --max-threads 200
# Output, one block per thread:
#   [unresolved|resolved][ outdated] <path>:<line> thread=<id>
#     <author> <date>: <body, cut at --body-chars>
# A line starting with "NOTE:" means the output is incomplete (more pages, or more comments in a thread).
set -euo pipefail

usage() { sed -n 2,10p "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 2 ] || usage
repo="$1" number="$2"; shift 2
state=unresolved body_chars=600 max_threads=200
while [ $# -gt 0 ]; do
  case "$1" in
    --state | --body-chars | --max-threads) [ $# -ge 2 ] || usage ;;
  esac
  case "$1" in
    --state) state="$2"; shift 2 ;;
    --body-chars) body_chars="$2"; shift 2 ;;
    --max-threads) max_threads="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "ERROR: bad owner/repo: $repo" >&2; exit 2; }
[[ "$number" =~ ^[0-9]{1,9}$ ]] || { echo "ERROR: bad PR number: $number" >&2; exit 2; }
case "$state" in unresolved | resolved | all) ;; *) echo "ERROR: bad --state: $state" >&2; exit 2 ;; esac
[[ "$body_chars" =~ ^[0-9]{1,4}$ ]] && [ "$body_chars" -le 5000 ] || { echo "ERROR: bad --body-chars" >&2; exit 2; }
[[ "$max_threads" =~ ^[0-9]{1,3}$ ]] && [ "$max_threads" -ge 1 ] && [ "$max_threads" -le 500 ] || { echo "ERROR: bad --max-threads" >&2; exit 2; }
owner="${repo%%/*}" name="${repo#*/}"

query='query($owner:String!,$name:String!,$number:Int!,$cursor:String){repository(owner:$owner,name:$name){pullRequest(number:$number){reviewThreads(first:50,after:$cursor){pageInfo{hasNextPage endCursor}nodes{id isResolved isOutdated path line originalLine comments(first:50){totalCount nodes{author{login}createdAt body}}}}}}}'

shown=0 cursor="" more=0
while :; do
  args=(-f query="$query" -f owner="$owner" -f name="$name" -F number="$number")
  [ -z "$cursor" ] || args+=(-f cursor="$cursor")
  page=$(gh api graphql "${args[@]}") || { echo "ERROR: gh api graphql failed" >&2; exit 1; }
  threads=$(jq -c '.data.repository.pullRequest.reviewThreads' <<< "$page")
  [ "$threads" != null ] || { echo "ERROR: PR not found: $repo#$number" >&2; exit 1; }
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    resolved=$(jq -r '.isResolved' <<< "$t")
    case "$state" in unresolved) [ "$resolved" = false ] || continue ;; resolved) [ "$resolved" = true ] || continue ;; esac
    if [ "$shown" -ge "$max_threads" ]; then more=1; break; fi
    shown=$((shown + 1))
    jq -r --argjson n "$body_chars" '
      "[\(if .isResolved then "resolved" else "unresolved" end)]\(if .isOutdated then " outdated" else "" end) \(.path):\(.line // .originalLine // 0) thread=\(.id)",
      (.comments.nodes[] | "  \(.author.login // "ghost") \(.createdAt): \(.body | gsub("[\\r\\n\\t]+"; " ") | if length > $n then .[0:$n] + "..." else . end)"),
      (if .comments.totalCount > (.comments.nodes | length) then "NOTE: this thread has \(.comments.totalCount) comments, only the first \(.comments.nodes | length) are shown" else empty end)
    ' <<< "$t"
  done < <(jq -c '.nodes[]' <<< "$threads")
  [ "$more" = 0 ] || break
  [ "$(jq -r '.pageInfo.hasNextPage' <<< "$threads")" = true ] || break
  cursor=$(jq -r '.pageInfo.endCursor' <<< "$threads")
done
[ "$more" = 0 ] || echo "NOTE: more threads exist beyond --max-threads $max_threads"
if [ "$shown" -eq 0 ]; then
  [ "$state" = all ] && echo "(no review threads)" || echo "(no $state review threads)"
fi
