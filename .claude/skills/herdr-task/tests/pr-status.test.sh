#!/usr/bin/env bash
# Run: bash tests/pr-status.test.sh   (a fake gh serves canned GraphQL answers per repo)
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
check_sh="$here/../scripts/watch.common.d/pr-status.sh"
fails=0
check() { if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
tmp=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$tmp/bin" "$HOME" "$tmp/fake" "$tmp/task/ws"
export FAKE="$tmp/fake" FAKE_LOG="$tmp/gh.log"
cat > "$tmp/bin/gh" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_LOG"
case "$*" in
  *"rate_limit"*) echo "${FAKE_RATE:-4000}"; exit 0 ;;
esac
[ ! -e "$FAKE/fail" ] || { echo "network down" >&2; exit 1; }
repo=$(printf '%s\n' "$@" | sed -n 's/^name=//p' | head -1)
if [[ "$*" == *"pullRequest(number"* ]]; then cat "$FAKE/gone.json"
elif [[ "$*" == *" after="* ]]; then cat "$FAKE/$repo.p2.json"
else cat "$FAKE/$repo.json"; fi
FAKE
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"

pr() {
  python3 - "$@" <<'P'
import json,sys
n,branch,author=sys.argv[1:4]
o=dict(a.split('=',1) for a in sys.argv[4:])
def who(x): return {"login":x,"__typename":"Bot" if x.endswith("-bot") else "User"}
node={"number":int(n),"title":"t"+n,"url":"https://github.com/o/r/pull/"+n,"isDraft":o.get("draft")=="1",
 "author":who(author),"headRefName":branch,"headRefOid":"HEAD1","headRepository":{"nameWithOwner":o.get("head","O/R")},
 "reviewDecision":o.get("decision") or None,
 "latestReviews":{"nodes":[{"state":x.split(":")[1].split("@")[0],"commit":{"oid":(x.split("@")[1] if "@" in x else "HEAD1")},"author":{"login":x.split(":")[0]}} for x in filter(None,o.get("latest","").split(","))]},"mergeable":o.get("mergeable","MERGEABLE"),"mergeStateStatus":o.get("merge","BLOCKED"),
 "isInMergeQueue":o.get("queue")=="1",
 "reviewThreads":{"pageInfo":{"hasNextPage":o.get("threadsmore")=="1"},"nodes":[{"isResolved":False}]*int(o.get("unresolved","0"))+[{"isResolved":True}]},
 "reviews":{"nodes":[{"id":"R"+x.split(":")[0],"state":x.split(":")[2],"author":who(x.split(":")[1])} for x in filter(None,o.get("reviews","").split(","))]},
 "comments":{"nodes":[{"id":"C"+x.split(":")[0],"author":who(x.split(":")[1])} for x in filter(None,o.get("comments","").split(","))]},
 "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":o.get("ci","PENDING")}}}]}}
print(json.dumps(node))
P
}
serve() {
  local f="$FAKE/$1.json" more="${MORE:-false}"; shift
  printf '{"data":{"viewer":{"login":"me"},"repository":{"pullRequests":{"pageInfo":{"hasNextPage":%s,"endCursor":"c1"},"nodes":[%s]}}}}' "$more" "$(IFS=,; echo "$*")" > "$f"
}
git init -q -b main "$tmp/repo"; git -C "$tmp/repo" commit -q --allow-empty -m a
git -C "$tmp/repo" remote add origin https://github.com/o/r.git
git -C "$tmp/repo" worktree add -q -b feat "$tmp/task/wt1"
printf "# tk\n- PR o/r#3 is ours\n" > "$tmp/task/TASK.md"
run() { (cd "$tmp/task" && HERDR_TASK=tk HERDR_TASK_DIR="$tmp/task" WATCH_STATE_DIR="$tmp/task/ws" PR_STATUS_NOW="${1:-2026-12-24}" bash "$check_sh"); }

touch "$FAKE/fail"
serve r "$(pr 1 feat me)" "$(pr 2 other bob)" "$(pr 3 mine me)"
[ -z "$(run)" ]; rm -f "$FAKE/fail"
[ -z "$(run)" ]; check "first run only records (silent), even after an earlier run whose queries failed" $?
[ -z "$(run)" ]; check "no change -> silent" $?

serve r "$(pr 1 feat me)" "$(pr 2 feat bob head=fork/r)" "$(pr 3 mine me)"
[ -z "$(run)" ]; check "a fork PR that reuses a worktree branch name is not watched" $?

# The author's other PRs in the repo are not the task's: only a worktree branch or a number in TASK.md / ACTIONS.md counts.
serve r "$(pr 1 feat me)" "$(pr 3 mine me)" "$(pr 9 old me)"
[ -z "$(run)" ]; check "an unrelated PR by the same author is ignored" $?
serve r "$(pr 1 feat me)" "$(pr 3 mine me)" "$(pr 9 old me decision=APPROVED merge=CLEAN ci=SUCCESS)"
[ -z "$(run)" ]; check "an unrelated approved PR by the same author does not notify" $?
printf "## 🟠 今週\n- **🟠 1 check https://github.com/o/r/pull/9 please**\n## ✅ 済み\n- **✅ 2 o/r#8 merged**\n" > "$tmp/task/ACTIONS.md"
serve r "$(pr 1 feat me)" "$(pr 3 mine me)" "$(pr 8 done me)" "$(pr 9 old me)"
out=$(run); [[ "$out" == *"#9"* && "$out" == *"opened"* && "$out" != *"#8"* ]]; check "a PR newly named in ACTIONS.md is picked up as opened; one under the finished heading is not" $?
serve r "$(pr 1 feat me)" "$(pr 3 mine me)" "$(pr 8 done me decision=APPROVED merge=CLEAN ci=SUCCESS)" "$(pr 9 old me decision=APPROVED merge=CLEAN ci=SUCCESS)"
out=$(run); [[ "$out" == *"#9"* && "$out" == *"READY"* && "$out" != *"#8"* ]]; check "a named PR is then tracked like any other (READY)" $?
printf "## 決済 の変更\n- o/r#9\n" > "$tmp/task/ACTIONS.md"
serve r "$(pr 1 feat me)" "$(pr 3 mine me)" "$(pr 9 old me decision=APPROVED merge=CLEAN ci=FAILURE)"
out=$(run); [[ "$out" == *"#9"* && "$out" == *"checks"* ]]; check "a heading containing 決済 is not treated as a finished section" $?
rm -f "$tmp/task/ACTIONS.md"
serve r "$(pr 1 feat me)" "$(pr 3 mine me)"; run > /dev/null

# State from before the scope change (entries without "w") is dropped quietly, not reported as merged later.
jq '.prs["o/r#77"] = {title:"old",url:"u",draft:false,decision:"NONE",merge:"CLEAN",conflict:false,queue:false,ci:"NONE",approvers:[],changes_requested:false,more:false,unresolved:0,rev:[],com:[]}' "$tmp/task/ws/pr-status.json" > "$tmp/st" && mv "$tmp/st" "$tmp/task/ws/pr-status.json"
echo '{"data":{"repository":{"p77":{"state":"MERGED"}}}}' > "$FAKE/gone.json"
serve r "$(pr 1 feat me)" "$(pr 3 mine me)"
[ -z "$(run)" ] && ! jq -e '.prs["o/r#77"]' "$tmp/task/ws/pr-status.json" > /dev/null; check "an old unscoped entry is pruned without a merged message" $?

serve r "$(pr 1 feat me decision=APPROVED merge=CLEAN ci=SUCCESS)" "$(pr 2 other bob)" "$(pr 3 mine me)"
out=$(run)
[[ "$out" == *"READY"* && "$out" == *"#1"* && "$out" == *"APPROVED"* && "$out" != *"#2"* ]]; check "approved+clean+no threads+not draft -> READY line; unrelated PR ignored" $?
[ -z "$(run)" ]; check "READY not repeated the same day" $?
out=$(run 2026-12-25); [[ "$out" == *"READY"* && "$out" == *"#1"* ]]; check "READY reminded once the next day" $?

# repos without required reviews leave reviewDecision null; a valid approval in latestReviews counts
serve r "$(pr 1 feat me merge=CLEAN ci=SUCCESS unresolved=1)" "$(pr 3 mine me)"; run 2026-12-25 > /dev/null
serve r "$(pr 1 feat me merge=CLEAN ci=SUCCESS latest=alice:APPROVED)" "$(pr 3 mine me)"
out=$(run 2026-12-25); [[ "$out" == *"READY"* && "$out" == *"#1"* && "$out" == *"approvals by alice"* ]]; check "null reviewDecision + a latest APPROVED -> READY" $?
serve r "$(pr 1 feat me merge=CLEAN ci=SUCCESS latest=me:APPROVED)" "$(pr 3 mine me)"
out=$(run 2026-12-25); [[ "$out" != *"READY"* ]]; check "the author's own approval does not count" $?
serve r "$(pr 1 feat me merge=CLEAN ci=SUCCESS latest=alice:APPROVED,bob:CHANGES_REQUESTED)" "$(pr 3 mine me)"
out=$(run 2026-12-25); [[ "$out" != *"READY"* ]]; check "a latest CHANGES_REQUESTED blocks READY" $?
serve r "$(pr 1 feat me merge=CLEAN ci=SUCCESS latest=alice:COMMENTED)" "$(pr 3 mine me)"
out=$(run 2026-12-25); [[ "$out" != *"READY"* ]]; check "no approval -> not READY" $?
serve r "$(pr 1 feat me decision=APPROVED merge=CLEAN ci=SUCCESS unresolved=2)" "$(pr 3 mine me)"
out=$(run 2026-12-25); [[ "$out" == *"unresolved 0->2"* && "$out" != *"READY"* ]]; check "unresolved threads block READY and are reported" $?

serve r "$(pr 1 feat me decision=APPROVED merge=CLEAN ci=SUCCESS reviews=1:alice:APPROVED,2:ci-bot:COMMENTED comments=1:alice,2:review-bot)" "$(pr 3 mine me)"
out=$(run 2026-12-25)
[[ "$out" == *"alice"* && "$out" == *"ci-bot"* && "$out" == *"review-bot"* ]]; check "new human and bot reviews/comments listed" $?

serve r "$(pr 1 feat me draft=1 decision=APPROVED merge=CLEAN ci=SUCCESS reviews=1:alice:APPROVED,2:ci-bot:COMMENTED comments=1:alice,2:review-bot)" "$(pr 3 mine me mergeable=CONFLICTING merge=DIRTY ci=FAILURE)"
out=$(run 2026-12-26)
[[ "$out" == *"back to draft"* && "$out" == *"conflict"* && "$out" == *"FAILURE"* && "$out" != *"READY"* ]]; check "draft, conflict and CI failure reported; draft is never READY" $?

serve r "$(pr 3 mine me mergeable=CONFLICTING merge=DIRTY ci=FAILURE queue=1)"
echo '{"data":{"repository":{"p1":{"state":"MERGED"}}}}' > "$FAKE/gone.json"
out=$(run 2026-12-26); [[ "$out" == *"#1"* && "$out" == *"merged"* && "$out" == *"merge queue"* ]]; check "a PR that left the open list is reported as merged; queue change reported" $?
[ -z "$(run 2026-12-26)" ]; check "merged PR is reported once" $?

touch "$FAKE/fail"
serve r "$(pr 3 mine me decision=APPROVED merge=CLEAN ci=SUCCESS)"
before=$(cat "$tmp/task/ws/pr-status.json")
[ -z "$(run 2026-12-27)" ] && [ "$(cat "$tmp/task/ws/pr-status.json")" = "$before" ]; check "a failed query is not a change and leaves the state alone" $?
rm -f "$FAKE/fail"
out=$(run 2026-12-27); [[ "$out" == *"#3"* ]]; check "after recovery the change is reported" $?

: > "$FAKE_LOG"; FAKE_RATE=10 run 2026-12-28 > /dev/null; ! grep -q "api graphql" "$FAKE_LOG"; check "low GraphQL quota -> no query" $?
: > "$FAKE_LOG"; run 2026-12-28 > /dev/null; [ "$(grep -c "api graphql" "$FAKE_LOG")" -le 2 ]; check "one query per repo (plus at most one for gone PRs)" $?
serve r "$(pr 3 mine me decision=APPROVED merge=CLEAN ci=SUCCESS threadsmore=1)"
out=$(run 2026-12-29); [[ "$out" != *"READY"* ]]; check "more threads than were fetched -> not READY" $?
MORE=true serve r "$(pr 4 x bob)"
serve r "$(pr 3 mine me decision=APPROVED merge=UNSTABLE ci=FAILURE)"; mv "$FAKE/r.json" "$FAKE/r.p2.json"
MORE=true serve r "$(pr 4 x bob)"
out=$(run 2026-12-29); [[ "$out" == *"#3"* && "$out" == *"FAILURE"* && "$out" != *"closed"* && "$out" != *"merged"* ]]; check "a watched PR on the second page of open PRs is read, not treated as gone" $?
# mergeable=UNKNOWN (GitHub is recomputing) keeps the previous conflict flag instead of flapping.
rm -f "$tmp/task/ws/pr-status.json" "$FAKE/r.p2.json"
serve r "$(pr 3 mine me mergeable=CONFLICTING merge=DIRTY)"; run 2026-12-30 > /dev/null
serve r "$(pr 3 mine me mergeable=UNKNOWN merge=UNKNOWN)"
out=$(run 2026-12-30); [[ "$out" != *"conflict"* ]]; check "UNKNOWN right after CONFLICTING is not 'conflict resolved'" $?
serve r "$(pr 3 mine me mergeable=CONFLICTING merge=DIRTY)"
out=$(run 2026-12-30); [[ "$out" != *"conflict"* ]]; check "CONFLICTING again after UNKNOWN is not a new 'merge conflict'" $?
serve r "$(pr 3 mine me mergeable=MERGEABLE merge=CLEAN)"
out=$(run 2026-12-30); [[ "$out" == *"conflict resolved"* ]]; check "a real resolution is still reported" $?
# An approved, clean PR that blinks to UNKNOWN keeps its READY state (no second READY line).
serve r "$(pr 3 mine me decision=APPROVED merge=CLEAN ci=SUCCESS)"
out=$(run 2026-12-31); [[ "$out" == *"READY"* ]]; check "READY is announced once for an approved clean PR" $?
serve r "$(pr 3 mine me decision=APPROVED mergeable=UNKNOWN merge=UNKNOWN ci=SUCCESS)"
out=$(run 2026-12-31); [[ "$out" != *"READY"* ]]; check "UNKNOWN keeps READY (silent)" $?
serve r "$(pr 3 mine me decision=APPROVED merge=CLEAN ci=SUCCESS)"
out=$(run 2026-12-31); [[ "$out" != *"READY"* ]]; check "back from UNKNOWN does not repeat READY" $?
# An approval on an older commit does not make the PR READY; it is reported as such.
rm -f "$tmp/task/ws/pr-status.json" "$FAKE/r.p2.json"
serve r "$(pr 3 mine me merge=CLEAN ci=SUCCESS)"; run 2026-12-31 > /dev/null
serve r "$(pr 3 mine me merge=CLEAN ci=SUCCESS latest=bot-bot:APPROVED@OLD1)"
out=$(run 2026-12-31); [[ "$out" == *"older commit by bot-bot"* && "$out" != *"READY"* ]]; check "an approval only on an older commit is reported and is not READY" $?
[ -z "$(run 2026-12-31)" ]; check "the stale approval is reported once" $?
serve r "$(pr 3 mine me merge=CLEAN ci=SUCCESS latest=bot-bot:APPROVED@OLD1,alice:APPROVED)"
out=$(run 2026-12-31); [[ "$out" == *"READY"* && "$out" == *"approvals by alice"* ]]; check "an approval on the current head makes it READY" $?
# reviewDecision=APPROVED with only an older-commit approval: still READY (GitHub says so), but the line says so.
rm -f "$tmp/task/ws/pr-status.json" "$FAKE/r.p2.json"
serve r "$(pr 3 mine me merge=CLEAN ci=SUCCESS)"; run 2026-12-31 > /dev/null
serve r "$(pr 3 mine me decision=APPROVED merge=CLEAN ci=SUCCESS latest=bot-bot:APPROVED@OLD1)"
out=$(run 2026-12-31); [[ "$out" == *"READY"* && "$out" == *"older commit by bot-bot"* ]]; check "READY from reviewDecision alone is marked as an older-commit approval" $?
exit "$fails"
