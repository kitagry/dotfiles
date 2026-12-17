#!/usr/bin/env bash
# Tests for schedule-wake.sh and watch.common.d/due.sh. Run: bash tests/due.test.sh
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
book="$here/../scripts/schedule-wake.sh"
due="$here/../scripts/watch.common.d/due.sh"
fails=0
check() { if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HERDR_TASKS_ROOT="$tmp/tasks" HOME="$tmp/home"
mkdir -p "$HERDR_TASKS_ROOT/t" "$HOME"
sched="$HERDR_TASKS_ROOT/t/notes/wake-schedule.tsv"

# schedule-wake: relative and absolute times, tabs / newlines in the text flattened.
bash "$book" t +90m "later one" > /dev/null; check "book +90m: exit 0" $?
bash "$book" t 2000-01-01T00:00:00Z "past
two	words" > /dev/null; check "book absolute: exit 0" $?
[ "$(wc -l < "$sched" | tr -d ' ')" = 2 ] && [ "$(sed -n 2p "$sched")" = "$(printf '2000-01-01T00:00:00Z\tpast two words')" ]; check "book: one line each, text flattened" $?
rel=$(sed -n 1p "$sched" | cut -f1)
[[ "$rel" > "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]]; check "book +90m: in the future" $?
bash "$book" t tomorrow "x" > /dev/null 2>&1; [ $? -eq 2 ]; check "book: bad time -> exit 2" $?
bash "$book" t +08m "leading zero" > /dev/null 2>&1; check "book +08m: not read as octal" $?
bash "$book" t +1mh "x" > /dev/null 2>&1; [ $? -eq 2 ]; check "book: +1mh -> exit 2" $?
sed -i.bak '$d' "$sched"; rm -f "$sched.bak"
bash "$book" nope +1m "x" > /dev/null 2>&1; [ $? -ne 0 ]; check "book: unknown task -> error" $?

# due: only the past line is printed, once; the future one stays.
out=$(cd "$HERDR_TASKS_ROOT/t" && bash "$due")
[[ "$out" == *"past two words"* ]] && [[ "$out" != *"later one"* ]]; check "due: prints the past wake-up only" $?
[ "$(wc -l < "$sched" | tr -d ' ')" = 1 ] && grep -q "past two words" "$HERDR_TASKS_ROOT/t/notes/wake-schedule.done.tsv"; check "due: moved to done, future kept" $?
[ -z "$(cd "$HERDR_TASKS_ROOT/t" && bash "$due")" ]; check "due: second run prints nothing" $?
mkdir -p "$tmp/empty"; [ -z "$(cd "$tmp/empty" && bash "$due")" ]; check "due: no schedule file -> nothing" $?

exit "$fails"
