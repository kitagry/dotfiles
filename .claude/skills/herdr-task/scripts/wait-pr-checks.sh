#!/usr/bin/env bash
# Waits for a PR's CI job by job (check runs on the head commit), not run by
# run: a workflow run with a job parked on Environment Approval never ends, so
# `gh run watch` would wait forever after the tests went green.
#
# Usage: wait-pr-checks.sh <owner/repo#N> [--timeout <minutes>]   (default 30)
#
# - Jobs waiting for approval (status WAITING), skipped, neutral and stale ones
#   are not waited for and not counted.
# - If any check is required by branch protection, only required ones count.
# - Success is declared only when two polls in a row see the same finished
#   checks, because right after a push one workflow can finish before another
#   has created its jobs.
# - If the head commit changes while waiting, that is printed and the new head
#   is judged from then on (same exit codes; the caller reads the line).
# - One GraphQL query per poll; when the rate limit runs low, it sleeps until
#   the reset.
#
# Exit: 0 all counted checks succeeded / 1 one failed, cancelled or timed out
#       (printed with its URL) / 2 usage / 3 timed out / 4 PR closed unmerged
# WAIT_PR_CHECKS_INTERVAL: seconds between polls (default 30).
set -uo pipefail

usage() {
  echo "usage: $0 <owner/repo#N> [--timeout <minutes>]" >&2
  exit 2
}

ref="" timeout_min=30
while [ $# -gt 0 ]; do
  case "$1" in
    --timeout)
      [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage
      timeout_min=$2
      shift
      ;;
    -*) usage ;;
    *)
      [ -z "$ref" ] || usage
      ref=$1
      ;;
  esac
  shift
done
[[ "$ref" =~ ^([^/#[:space:]]+)/([^/#[:space:]]+)#([0-9]+)$ ]] || usage
owner=${BASH_REMATCH[1]} name=${BASH_REMATCH[2]} number=${BASH_REMATCH[3]}
interval=${WAIT_PR_CHECKS_INTERVAL:-30}
[[ "$interval" =~ ^[0-9]+$ ]] || usage
# 10#: a leading zero ("08") would otherwise be read as octal.
deadline=$(($(date +%s) + 10#$timeout_min * 60))

# shellcheck disable=SC2016 # GraphQL variables, not shell ones
query='query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      state
      headRefOid
      commits(last: 1) { nodes { commit { oid statusCheckRollup { contexts(first: 100) { nodes {
        __typename
        ... on CheckRun { name status conclusion detailsUrl isRequired(pullRequestNumber: $number) }
        ... on StatusContext { context state targetUrl isRequired(pullRequestNumber: $number) }
      } } } } } }
    }
  }
  rateLimit { remaining resetAt }
}'

# Prints one "<kind>\t<name>\t<detail>\t<url>" line per check of the head
# commit, kind being ok / pending / waiting / ignore / fail. Only required
# checks are printed when there are any.
classify() {
  jq -r '
    [.data.repository.pullRequest.commits.nodes[0].commit.statusCheckRollup.contexts.nodes // [] | .[]
     | if .__typename == "CheckRun" then
         {name, url: .detailsUrl, req: .isRequired,
          detail: (if .status == "COMPLETED" then .conclusion else .status end),
          kind: (if .status == "WAITING" then "waiting"
                 elif .status != "COMPLETED" then "pending"
                 elif .conclusion == "SUCCESS" then "ok"
                 elif (.conclusion | IN("SKIPPED", "NEUTRAL", "STALE")) then "ignore"
                 else "fail" end)}
       else
         {name: .context, url: .targetUrl, req: .isRequired, detail: .state,
          kind: (if .state == "SUCCESS" then "ok"
                 elif (.state | IN("PENDING", "EXPECTED")) then "pending"
                 else "fail" end)}
       end] as $all
    | (if any($all[]; .req) then [$all[] | select(.req)] else $all end)[]
    | [.kind, .name, .detail, (.url // "")] | @tsv'
}

names() { # <kind>  (reads classify output from $checks)
  awk -F'\t' -v k="$1" '$1 == k { printf "%s%s", sep, $2; sep = ", " }' <<< "$checks"
}

prev_head="" prev_summary="" checks="" prev_done=""
while :; do
  if resp=$(gh api graphql -f query="$query" -f owner="$owner" -f name="$name" -F number="$number" 2>&1) &&
    head=$(jq -er '.data.repository.pullRequest.headRefOid' <<< "$resp" 2>/dev/null); then
    state=$(jq -r '.data.repository.pullRequest.state' <<< "$resp")
    if [ "$state" = CLOSED ]; then
      echo "$ref was closed without merging"
      exit 4
    fi
    if [ -n "$prev_head" ] && [ "$head" != "$prev_head" ]; then
      echo "head changed: ${prev_head:0:7} -> ${head:0:7}; waiting for the new head's checks"
      prev_summary="" prev_done=""
    fi
    prev_head=$head
    checks=$(classify <<< "$resp")

    if grep -q '^fail' <<< "$checks"; then
      echo "${head:0:7}: failed:"
      awk -F'\t' '$1 == "fail" { printf "  %s (%s) %s\n", $2, $3, $4 }' <<< "$checks"
      exit 1
    fi
    if [ -z "$checks" ]; then
      summary="no checks reported yet"
    elif ! grep -q '^pending' <<< "$checks" && [ "$checks" != "$prev_done" ]; then
      # Right after a push a fast job can finish before the other workflows
      # have created theirs, so only trust a finished set seen twice in a row.
      prev_done=$checks
      summary="all reported checks passed; confirming on the next poll"
    elif ! grep -q '^pending' <<< "$checks"; then
      line="${head:0:7}: all checks passed ($(names ok))"
      approval=$(names waiting)
      [ -z "$approval" ] || line+="; not waiting for approval: $approval"
      echo "$line"
      exit 0
    else
      prev_done=""
      summary="running: $(names pending)"
    fi
    if [ "$summary" != "$prev_summary" ]; then
      echo "${head:0:7}: $summary"
      prev_summary=$summary
    fi

    # Keep a margin for the human's own gh use instead of draining the quota.
    remaining=$(jq -r '.data.rateLimit.remaining // 5000' <<< "$resp")
    if [ "$remaining" -lt 100 ]; then
      reset=$(jq -r '.data.rateLimit.resetAt | fromdateiso8601' <<< "$resp")
      wait_s=$((reset - $(date +%s)))
      echo "rate limit low ($remaining left); sleeping ${wait_s}s until the reset" >&2
      left=$((deadline - $(date +%s)))
      [ "$wait_s" -gt "$left" ] && wait_s=$left
      [ "$wait_s" -gt 0 ] && sleep "$wait_s"
    fi
  elif grep -q 'Could not resolve to a' <<< "$resp"; then
    # A wrong owner/repo/number never starts resolving; retrying would only burn the timeout.
    echo "${resp//$'\n'/ }" >&2
    exit 2
  else
    echo "gh failed, retrying: ${resp//$'\n'/ }" >&2
  fi

  if [ "$(date +%s)" -ge "$deadline" ]; then
    echo "timed out after ${timeout_min}m; still running: $(names pending)"
    exit 3
  fi
  sleep "$interval"
done
