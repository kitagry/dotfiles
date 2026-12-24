#!/usr/bin/env bash
# Run: bash tests/review-threads.test.sh   (a fake gh serves two pages of review threads)
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
s="$here/../scripts/review-threads.sh"
fails=0
check() { if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_LOG"
if [[ "$*" == *"cursor=C1"* ]]; then
  echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"id":"T3","isResolved":false,"isOutdated":false,"path":"c.go","line":3,"originalLine":3,"comments":{"totalCount":1,"nodes":[{"author":null,"createdAt":"2026-01-03","body":"third"}]}}]}}}}}'
else
  echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":true,"endCursor":"C1"},"nodes":[{"id":"T1","isResolved":true,"isOutdated":false,"path":"a.go","line":1,"originalLine":1,"comments":{"totalCount":1,"nodes":[{"author":{"login":"alice"},"createdAt":"2026-01-01","body":"fix\nthis"}]}},{"id":"T2","isResolved":false,"isOutdated":true,"path":"b.go","line":null,"originalLine":7,"comments":{"totalCount":60,"nodes":[{"author":{"login":"bob"},"createdAt":"2026-01-02","body":"abcdefghij"},{"author":{"login":"alice"},"createdAt":"2026-01-02","body":"reply"}]}}]}}}}}'
fi
FAKE
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/log"
out=$(bash "$s" o/r 5 --state all)
[[ "$out" == *"[resolved] a.go:1 thread=T1"* && "$out" == *"alice 2026-01-01: fix this"* && "$out" == *"[unresolved] outdated b.go:7"* && "$out" == *"[unresolved] c.go:3 thread=T3"* && "$out" == *"ghost"* ]]; check "all threads over two pages, outdated, line fallback, ghost author" $?
[[ "$out" == *"NOTE: this thread has 60 comments, only the first 2"* ]]; check "truncated comments are flagged" $?
out=$(bash "$s" o/r 5)
[[ "$out" != *T1* && "$out" == *T2* && "$out" == *T3* ]]; check "default shows only unresolved" $?
out=$(bash "$s" o/r 5 --state resolved --body-chars 2); [[ "$out" == *"fi..."* && "$out" != *T2* ]]; check "resolved filter and body cut" $?
out=$(bash "$s" o/r 5 --state all --max-threads 2); [[ "$out" == *"NOTE: more threads exist beyond --max-threads 2"* && "$out" != *T3* ]]; check "max-threads is reported" $?
: > "$FAKE_LOG"
for bad in "o/r 5 --state" "o/r;x 5" "o/r x" "o 5" "o/r 5 --state x" "o/r 5 --body-chars 99999" "o/r 5 --query foo" "o/r 5 --max-threads 0"; do
  bash "$s" $bad > /dev/null 2>&1; [ $? -eq 2 ] || { echo "FAIL rejects: $bad"; fails=$((fails + 1)); }
done
[ ! -s "$FAKE_LOG" ]; check "bad arguments never reach gh" $?
: > "$FAKE_LOG"; bash "$s" 1234/5678 5 > /dev/null
grep -q -- "-f owner=1234" "$FAKE_LOG" && grep -q -- "-f name=5678" "$FAKE_LOG"; check "owner and name are sent as strings (-f, not -F)" $?
grep -q mutation "$s" && { echo "FAIL script mentions mutation"; fails=$((fails + 1)); } || echo "ok   no mutation in script"
exit "$fails"
