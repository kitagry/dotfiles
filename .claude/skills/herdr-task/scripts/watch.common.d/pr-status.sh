#!/usr/bin/env bash
# Common watch check (every task, cwd = the task dir): one message when something changes on an open PR of
# the task. Replaces the hand-written PR watches in watch.d, which kept missing approvals.
#
# Watched: open PRs that belong to the task: the head branch is a worktree branch of the task, or the PR
# number is written in the task's TASK.md / ACTIONS.md (a PR URL or owner/repo#N, outside the finished
# sections: a heading with ✅, Done or 済み; not a bare 済, which is in 決済). Other PRs of the same author in the same repos are NOT watched:
# they reached every task sharing the repo (2026-12-28).
# One GraphQL query per repo (plus one for PRs that left the open list, to see whether they merged or closed).
# Reported: draft, reviewDecision, new reviews and comments (humans and bots separately), checks state,
# unresolved review threads, merge conflict, merge queue, merged/closed.
# "READY to merge" is a separate, prominent line when the PR is approved, its required checks pass
# (mergeStateStatus CLEAN/UNSTABLE/HAS_HOOKS), no thread is unresolved, it is not a draft, has no conflict and
# is not queued; it is repeated once a day while the PR stays open.
# A repo is only recorded the first time it is fetched successfully (no "opened" noise, also when an earlier
# query failed). A failed query changes nothing and prints nothing.
# GitHub answers mergeable=UNKNOWN while it recomputes; that keeps the previous conflict flag and mergeStateStatus (it
# used to count as "conflict resolved", then "merge conflict" on the next tick, and drop READY, then repeat it).
# An approval counts only when it was given on the current head commit (latestReviews.commit vs headRefOid); one on
# an older commit is reported once as "approved only at an older commit" and does not make the PR READY (unless
# GitHub itself says reviewDecision=APPROVED).
# State: $WATCH_STATE_DIR/pr-status.json. bash 3.2 (launchd starts /bin/bash).
set -uo pipefail

dir="${HERDR_TASK_DIR:-$PWD}"
state="${WATCH_STATE_DIR:-$dir/watch.state/common}"
today="${PR_STATUS_NOW:-$(date +%F)}"
state_file="$state/pr-status.json"
start=$SECONDS

left=$(gh api rate_limit --jq .resources.graphql.remaining 2> /dev/null || echo 0)
[ "${left:-0}" -ge 200 ] || exit 0

pairs=$(mktemp); nums=$(mktemp); trap 'rm -f "$pairs" "$nums"' EXIT
add_pair() { # <worktree path>
  local wt="$1" b nwo
  b=$(git -C "$wt" branch --show-current 2> /dev/null) || return 0
  [ -n "$b" ] || return 0
  nwo=$(git -C "$wt" remote get-url origin 2> /dev/null | sed -E 's#.*github.com[:/]##; s#\.git$##')
  case "$nwo" in '' | */*/* | *:* | *@* | *' '*) return 0 ;; esac
  case "$nwo" in */*) printf '%s\t%s\n' "$nwo" "$b" >> "$pairs" ;; esac
}
for wt in "$dir"/*/; do
  [ -e "${wt}.git" ] && add_pair "${wt%/}"
done
if [ -f "$dir/.adopted" ]; then
  while IFS=$'\t' read -r _ path; do [ -n "$path" ] && add_pair "$path"; done < "$dir/.adopted"
fi
# PRs the task names: "owner/repo<TAB>number".
for f in "$dir/TASK.md" "$dir/ACTIONS.md"; do
  [ -f "$f" ] || continue
  awk '/^#+ /{skip = ($0 ~ /✅|Done|済み/)} !skip' "$f" | {
    grep -oE 'github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+' || true
  } | sed -E 's#^github\.com/##; s#/pull/#\t#; s/#/\t/' >> "$nums"
done
[ -s "$pairs" ] || [ -s "$nums" ] || exit 0

[ -s "$state_file" ] || { echo '{"prs":{},"repos":[]}' > "$state_file.tmp" && mv "$state_file.tmp" "$state_file"; }

query='query($owner:String!,$name:String!,$after:String){viewer{login}repository(owner:$owner,name:$name){pullRequests(states:OPEN,first:50,after:$after,orderBy:{field:UPDATED_AT,direction:DESC}){pageInfo{hasNextPage endCursor}nodes{number title url isDraft author{login __typename}headRefName headRefOid headRepository{nameWithOwner}reviewDecision mergeable mergeStateStatus isInMergeQueue reviewThreads(first:100){pageInfo{hasNextPage}nodes{isResolved}}latestReviews(first:30){nodes{state author{login} commit{oid}}}reviews(last:30){nodes{id state author{login __typename}}}comments(last:30){nodes{id author{login __typename}}}commits(last:1){nodes{commit{statusCheckRollup{state}}}}}}}}'

norm='
  . as $r
  | [$r.data.repository.pullRequests.nodes[]
     | .author.login as $pa | .headRefOid as $head
     | select(((.headRefName as $h | $br | index($h)) and ((.headRepository.nameWithOwner // "") | ascii_downcase) == ($nwo | ascii_downcase)) or (.number as $n | $nm | index($n)))
     | {key: "\($nwo)#\(.number)", value: {
         w: true, title: (.title[0:60]), url, draft: .isDraft, decision: (.reviewDecision // "NONE"),
         merge: .mergeStateStatus, conflict: (.mergeable == "CONFLICTING"), unknown: (.mergeable == "UNKNOWN"), queue: .isInMergeQueue,
         ci: (.commits.nodes[0].commit.statusCheckRollup.state // "NONE"),
         approvers: ([.latestReviews.nodes[] | select(.state == "APPROVED" and (.author.login // "") != $pa and (.commit == null or .commit.oid == $head)) | .author.login] | unique),
         stale: ([.latestReviews.nodes[] | select(.state == "APPROVED" and (.author.login // "") != $pa and (.commit != null and .commit.oid != $head)) | .author.login] | unique),
         changes_requested: ([.latestReviews.nodes[] | select(.state == "CHANGES_REQUESTED")] | length > 0),
         more: (.reviewThreads.pageInfo.hasNextPage // false),
         unresolved: ([.reviewThreads.nodes[] | select(.isResolved | not)] | length),
         rev: [.reviews.nodes[] | {id, who: (.author.login // "ghost"), bot: (.author.__typename == "Bot"), state}],
         com: [.comments.nodes[] | {id, who: (.author.login // "ghost"), bot: (.author.__typename == "Bot")}]}}]
  | from_entries'

cur='{}' fetched='[]'
for nwo in $(cut -f1 "$pairs" "$nums" | sort -uf); do
  [ $((SECONDS - start)) -lt 40 ] || break
  got=0
  br=$(awk -F'\t' -v n="$nwo" 'tolower($1) == tolower(n) {print $2}' "$pairs" | jq -R . | jq -sc .)
  nm=$(awk -F'\t' -v n="$nwo" 'tolower($1) == tolower(n) {print $2}' "$nums" | jq -R 'tonumber' | jq -sc .)
  after=''
  for _page in 1 2 3 4; do
    if [ -n "$after" ]; then
      resp=$(gh api graphql -f query="$query" -f owner="${nwo%%/*}" -f name="${nwo#*/}" -f after="$after" 2> /dev/null) || break
    else
      resp=$(gh api graphql -f query="$query" -f owner="${nwo%%/*}" -f name="${nwo#*/}" 2> /dev/null) || break
    fi
    part=$(jq -c --arg nwo "$nwo" --argjson br "$br" --argjson nm "$nm" "$norm" <<< "$resp" 2> /dev/null) || break
    [ -n "$part" ] || break
    cur=$(jq -c -s '.[0] + .[1]' <(echo "$cur") <(echo "$part"))
    got=1
    after=$(jq -r '.data.repository.pullRequests.pageInfo | if .hasNextPage then .endCursor else empty end' <<< "$resp" 2> /dev/null)
    [ -n "$after" ] && [ $((SECONDS - start)) -lt 40 ] || break
  done
  [ "$got" = 1 ] || continue
  fetched=$(jq -c --arg n "$nwo" '. + [$n]' <<< "$fetched")
done

# PRs we knew as open that are no longer listed: ask whether they merged or closed.
goneinfo='{}'
gone=$(jq -r --argjson cur "$cur" --argjson f "$fetched" '
  .prs | to_entries[] | select(.value.w == true) | .key | select((split("#")[0] as $r | $f | index($r)) and ($cur[.] | not))' "$state_file")
if [ -n "$gone" ] && [ $((SECONDS - start)) -lt 45 ]; then
  for nwo in $(printf '%s\n' "$gone" | sed 's/#.*//' | sort -u); do
    aliases=$(printf '%s\n' "$gone" | awk -F'#' -v n="$nwo" '$1 == n {printf "p%s: pullRequest(number:%s){state} ", $2, $2}')
    resp=$(gh api graphql -f query="query(\$owner:String!,\$name:String!){repository(owner:\$owner,name:\$name){$aliases}}" \
      -f owner="${nwo%%/*}" -f name="${nwo#*/}" 2> /dev/null) || continue
    goneinfo=$(jq -c --arg n "$nwo" -s '.[0] + (.[1].data.repository // {} | to_entries | map({key: "\($n)#\(.key[1:])", value: .value.state}) | from_entries)' \
      <(echo "$goneinfo") <(echo "$resp") 2> /dev/null) || true
  done
fi

result=$(jq -c --argjson cur "$cur" --argjson f "$fetched" --argjson gi "$goneinfo" --arg today "$today" '
  def approved($n): $n.decision == "APPROVED"
                    or ($n.decision != "CHANGES_REQUESTED" and ($n.changes_requested | not) and (($n.approvers // []) | length) > 0);
  def ready($n): ($n.draft | not) and approved($n) and ($n.merge | IN("CLEAN","UNSTABLE","HAS_HOOKS"))
                 and $n.unresolved == 0 and ($n.more | not) and ($n.conflict | not) and ($n.queue | not);
  def who: map(if .bot then "\(.who)(bot)" else .who end) | join(", ");
  .prs as $old | (.repos // []) as $seen
  | ($cur | to_entries | map(
      .key as $k | .value as $n0 | ($old[$k]) as $o
      | ($n0 | if .unknown and $o != null then .conflict = $o.conflict | .merge = $o.merge else . end) as $n
      | if $o == null then {k: $k, n: ($n + {ready: ready($n), notice: null}), m: (if (($k | split("#")[0]) as $r | $seen | index($r)) then ["opened"] else [] end), r: false}
        else
          ([ (if $o.draft != $n.draft then (if $n.draft then "back to draft" else "ready for review" end) else empty end),
             (if ($o.approvers // []) != ($n.approvers // []) then "approvals by " + (($n.approvers // []) | if length == 0 then "nobody" else join(", ") end) else empty end),
             (if $o.stale != null and $o.stale != ($n.stale // []) and (($n.stale // []) | length) > 0 and (($n.approvers // []) | length) == 0 then "approved only at an older commit by " + (($n.stale // []) | join(", ")) + ", not the current head (needs a new approval or the self-check)" else empty end),
             (if $o.decision != $n.decision then "review decision \($o.decision)->\($n.decision)" else empty end),
             (($n.rev | map(select(.id as $i | ($o.rev | map(.id) | index($i)) | not))) as $nr
                | if ($nr | length) > 0 then "new review: " + ($nr | map(if .bot then "\(.who)(bot) \(.state)" else "\(.who) \(.state)" end) | join(", ")) else empty end),
             (($n.com | map(select(.id as $i | ($o.com | map(.id) | index($i)) | not))) as $nc
                | if ($nc | length) > 0 then "new comment: " + ($nc | who) else empty end),
             (if $o.ci != $n.ci then "checks \($o.ci)->\($n.ci)" else empty end),
             (if $o.unresolved != $n.unresolved then "unresolved \($o.unresolved)->\($n.unresolved)" else empty end),
             (if (($o.conflict | not) and $n.conflict) then "merge conflict" elif ($o.conflict and ($n.conflict | not)) then "conflict resolved" else empty end),
             (if $o.queue != $n.queue then (if $n.queue then "entered merge queue" else "left merge queue" end) else empty end)
           ]) as $m
          | (ready($n)) as $rd
          | {k: $k, n: ($n + {ready: $rd, notice: (if $rd then ($o.notice // null) else null end)}), m: $m,
             r: ($rd and (($o.ready // false | not) or $o.notice != $today))}
        end)) as $rows
  | ($old | to_entries | map(select(.value.w == true and (.key as $k | ($cur[$k] | not) and (($gi[$k] // "") | IN("MERGED","CLOSED") | not)))) | from_entries) as $carried
  | ($old | to_entries | map(select(.value.w == true and (.key as $k | ($cur[$k] | not) and ($gi[$k] | IN("MERGED","CLOSED")))))) as $ended
  | {repos: (($seen + $f) | unique), prs: ($carried + ($rows | map({key: .k, value: (.n + (if .r then {notice: $today} else {} end))}) | from_entries)),
     msgs: ((($rows | map(select(.r)) | map("READY to merge: \(.k) \(.n.title) (\(.n.url)) is approved, checks pass, no unresolved threads" + (if ((.n.approvers // []) | length) == 0 and ((.n.stale // []) | length) > 0 then " (NOTE: GitHub counts it as approved, but the approval was given at an older commit by " + (.n.stale | join(", ")) + ", not the current head; do the self-check on the later diff)" else "" end)))
            + ($rows | map(select((.m | length) > 0) | "\(.k) \(.n.title) (\(.n.url)): " + (.m | join("; "))))
            + ($ended | map("\(.key) \(.value.title): \(($gi[.key] | ascii_downcase))")))
           )}' "$state_file" 2> /dev/null) || exit 0
[ -n "$result" ] || exit 0

jq -c '{prs, repos}' <<< "$result" > "$state_file.tmp" && mv "$state_file.tmp" "$state_file"
jq -r '.msgs | join(" | ")' <<< "$result"
