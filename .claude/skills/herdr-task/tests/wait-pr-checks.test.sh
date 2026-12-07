#!/usr/bin/env bash
# Tests for wait-pr-checks.sh with a fake `gh` on PATH. Each poll returns the
# next canned GraphQL response (responses/1.json, 2.json, ...); the last one
# repeats. A response file ending in .err makes gh fail for that poll.
# Run: bash tests/wait-pr-checks.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/wait-pr-checks.sh"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() {
  tmp=$(mktemp -d)
  tmps+=("$tmp")
  mkdir -p "$tmp/bin" "$tmp/responses"
  cat > "$tmp/bin/gh" <<'FAKE'
#!/usr/bin/env bash
dir="$(dirname "$0")/.."
echo "$*" >> "$dir/calls"
n=$(( $(cat "$dir/count" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$dir/count"
last=$(ls "$dir/responses" | sed 's/\..*//' | sort -n | tail -1)
[ "$n" -gt "$last" ] && n=$last
if [ -e "$dir/responses/$n.err" ]; then
  if [ -s "$dir/responses/$n.err" ]; then cat "$dir/responses/$n.err" >&2; else echo "fake gh: HTTP 502" >&2; fi
  exit 1
fi
cat "$dir/responses/$n.json"
FAKE
  chmod +x "$tmp/bin/gh"
  export PATH="$tmp/bin:$PATH"
  export WAIT_PR_CHECKS_INTERVAL=0
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

# Check run node: <name> <status> [conclusion] [isRequired]
run() {
  local c=null
  [ -n "${3:-}" ] && c="\"$3\""
  printf '{"__typename":"CheckRun","name":"%s","status":"%s","conclusion":%s,"isRequired":%s,"detailsUrl":"https://example.com/%s"}' \
    "$1" "$2" "$c" "${4:-false}" "$1"
}

# Writes responses/<n>.json: <n> <head oid> <pr state> <node>...
resp() {
  local n=$1 oid=$2 state=$3
  shift 3
  local nodes
  nodes=$(IFS=,; echo "$*")
  printf '{"data":{"repository":{"pullRequest":{"state":"%s","headRefOid":"%s","commits":{"nodes":[{"commit":{"oid":"%s","statusCheckRollup":{"contexts":{"nodes":[%s]}}}}]}}},"rateLimit":{"remaining":4000,"resetAt":"2026-12-05T00:00:00Z"}}}' \
    "$state" "$oid" "$oid" "$nodes" > "$tmp/responses/$n.json"
}

wait_checks() { # <args>... ; sets out, code
  out=$(bash "$script" "$@" 2>&1)
  code=$?
}

# 1. All checks succeed: exit 0 once a second poll confirms it, via gh api graphql.
setup
resp 1 aaa1111 OPEN "$(run test COMPLETED SUCCESS)" "$(run lint COMPLETED SUCCESS)"
wait_checks 'kitagry/dotfiles#63'
[ "$code" -eq 0 ]; check "all success: exit 0 (got $code: $out)" $?
[ "$(cat "$tmp/count")" -eq 2 ]; check "all success: two gh calls (find, confirm)" $?
grep -q 'api graphql' "$tmp/calls"; check "all success: uses gh api graphql" $?

# 2. Running, then a failure: exit 1 with the failed job's name and URL.
setup
resp 1 aaa1111 OPEN "$(run test IN_PROGRESS)" "$(run lint COMPLETED SUCCESS)"
resp 2 aaa1111 OPEN "$(run test COMPLETED FAILURE)" "$(run lint COMPLETED SUCCESS)"
wait_checks 'kitagry/dotfiles#63'
[ "$code" -eq 1 ]; check "failure: exit 1 (got $code)" $?
grep -q 'test.*FAILURE.*https://example.com/test' <<< "$out"; check "failure: names the job and its URL ($out)" $?

# 3. cancelled / timed_out fail as well, even while others still run.
for c in CANCELLED TIMED_OUT; do
  setup
  resp 1 aaa1111 OPEN "$(run build COMPLETED "$c")" "$(run test IN_PROGRESS)"
  wait_checks 'kitagry/dotfiles#63'
  [ "$code" -eq 1 ]; check "$c: exit 1 right away (got $code)" $?
done

# 4. A job waiting for Environment Approval, skipped and neutral jobs are not waited for.
setup
resp 1 aaa1111 OPEN "$(run test COMPLETED SUCCESS)" "$(run deploy-dev WAITING)" \
  "$(run optional COMPLETED SKIPPED)" "$(run info COMPLETED NEUTRAL)"
wait_checks 'kitagry/dotfiles#63'
[ "$code" -eq 0 ]; check "waiting/skipped/neutral: exit 0 (got $code: $out)" $?

# 5. When some checks are required, only those count: a failing optional one is ignored.
setup
resp 1 aaa1111 OPEN "$(run test COMPLETED SUCCESS true)" "$(run rebake COMPLETED FAILURE)"
wait_checks 'kitagry/dotfiles#63'
[ "$code" -eq 0 ]; check "required only: optional failure ignored (got $code: $out)" $?

# 6. No checks reported yet: keep waiting (empty, found, confirmed = 3 polls).
setup
resp 1 aaa1111 OPEN
resp 2 aaa1111 OPEN "$(run test COMPLETED SUCCESS)"
wait_checks 'kitagry/dotfiles#63'
polls=$(cat "$tmp/count")
[ "$code" -eq 0 ] && [ "$polls" -eq 3 ]; check "no checks yet: waits for them (got $code, polls $polls)" $?

# 7. The head moves while waiting: say so, then judge the new head only.
setup
resp 1 aaa1111 OPEN "$(run test IN_PROGRESS)"
resp 2 bbb2222 OPEN "$(run test COMPLETED SUCCESS)"
wait_checks 'kitagry/dotfiles#63'
[ "$code" -eq 0 ]; check "head change: exit 0 on the new head (got $code)" $?
grep -q 'head changed.*aaa1111.*bbb2222' <<< "$out"; check "head change: reported ($out)" $?

# 8. Out of time: exit 3, naming the jobs still running.
setup
resp 1 aaa1111 OPEN "$(run test IN_PROGRESS)"
wait_checks 'kitagry/dotfiles#63' --timeout 0
[ "$code" -eq 3 ]; check "timeout: exit 3 (got $code)" $?
grep -q 'test' <<< "$out"; check "timeout: names the running job ($out)" $?

# 9. A closed PR: exit 4.
setup
resp 1 aaa1111 CLOSED "$(run test IN_PROGRESS)"
wait_checks 'kitagry/dotfiles#63'
[ "$code" -eq 4 ]; check "closed PR: exit 4 (got $code)" $?

# 10. A failing gh call is retried on the next poll.
setup
touch "$tmp/responses/1.err"
resp 2 aaa1111 OPEN "$(run test COMPLETED SUCCESS)"
wait_checks 'kitagry/dotfiles#63'
[ "$code" -eq 0 ]; check "gh error: retried (got $code: $out)" $?

# 12. Owner and repo names go as GraphQL strings even when they look like numbers.
setup
resp 1 aaa1111 OPEN "$(run test COMPLETED SUCCESS)"
wait_checks 'kitagry/2048#63'
calls=$(cat "$tmp/calls")
grep -q -- '-f name=2048' <<< "$calls"; check "numeric repo name: passed as a string ($calls)" $?

# 13. Timed out before any poll succeeded: exit 3 without an unbound-variable error.
setup
touch "$tmp/responses/1.err"
wait_checks 'kitagry/dotfiles#63' --timeout 0
[ "$code" -eq 3 ] && ! grep -q 'unbound' <<< "$out"; check "timeout without a good poll: exit 3 cleanly (got $code: $out)" $?

# 14. A PR or repo that does not exist: exit 2 right away instead of retrying until the timeout.
setup
printf 'GraphQL: Could not resolve to a PullRequest with the number of 999. (repository.pullRequest)' > "$tmp/responses/1.err"
wait_checks 'kitagry/dotfiles#999'
polls=$(cat "$tmp/count")
[ "$code" -eq 2 ] && [ "$polls" -eq 1 ]; check "missing PR: exit 2 after one call (got $code: $out)" $?

# 15. A timeout with a leading zero is decimal, not an octal error.
setup
resp 1 aaa1111 OPEN "$(run test COMPLETED SUCCESS)"
wait_checks 'kitagry/dotfiles#63' --timeout 08
[ "$code" -eq 0 ]; check "timeout 08: accepted (got $code: $out)" $?

# 11. Bad arguments: exit 2 without calling gh.
for args in "" "kitagry/dotfiles" "kitagry/dotfiles#x" "kitagry/dotfiles#63 --timeout" "kitagry/dotfiles#63 --timeout abc" "kitagry/dotfiles#63 --bogus"; do
  setup
  # shellcheck disable=SC2086 # split on purpose: each case is a word list
  wait_checks $args
  [ "$code" -eq 2 ] && [ ! -e "$tmp/calls" ]; check "usage '$args': exit 2 (got $code)" $?
done

# 16. Right after a push a fast job can finish before the others are created:
#     success needs two polls in a row seeing the same finished checks.
setup
resp 1 aaa1111 OPEN "$(run lint COMPLETED SUCCESS)"
resp 2 aaa1111 OPEN "$(run lint COMPLETED SUCCESS)" "$(run test QUEUED)"
resp 3 aaa1111 OPEN "$(run lint COMPLETED SUCCESS)" "$(run test COMPLETED FAILURE)"
wait_checks 'kitagry/dotfiles#63'
[ "$code" -eq 1 ]; check "late job: not declared green on the first poll (got $code: $out)" $?

exit "$fails"
