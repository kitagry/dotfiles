#!/usr/bin/env bash
# Tests for tidy_slot_id, watch.common.d/tidy-tabs.sh and archive-candidates.sh with a fake herdr / gh.
# Run: bash tests/tidy.test.sh
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
scripts="$here/../scripts"
fails=0
check() { if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" HERDR_TASKS_ROOT="$tmp/tasks" XDG_CONFIG_HOME="$tmp/home/.config"
export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$tmp/bin" "$HOME" "$HERDR_TASKS_ROOT"
cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
case "$1 $2" in
  "workspace list") echo '{"result":{"workspaces":[]}}' ;;
  "agent list") echo '{"result":{"agents":[]}}' ;;
  *) echo '{}' ;;
esac
FAKE
cat > "$tmp/bin/gh" <<'FAKE'
#!/usr/bin/env bash
case " $* " in
  *" rate_limit "*) echo "${FAKE_RATE:-4000}" ;;
  *" --head fresh "*) echo "NONE -" ;;
  *" pr list "*) echo "${FAKE_PR:-NONE -}" ;;
  *) echo 0 ;;
esac
FAKE
chmod +x "$tmp/bin/herdr" "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"

slot() { TIDY_NOW="$1" bash -c "source '$scripts/lib.sh'; tidy_slot_id"; }
[ -z "$(slot '2026-12-22 0929')" ] && [ "$(slot '2026-12-22 0930')" = 2026-12-22-0930 ] \
  && [ "$(slot '2026-12-22 1329')" = 2026-12-22-0930 ] && [ "$(slot '2026-12-22 1330')" = 2026-12-22-1330 ] \
  && [ "$(slot '2026-12-22 1729')" = 2026-12-22-1330 ] && [ "$(slot '2026-12-22 2359')" = 2026-12-22-1730 ]; check "slots" $?

mk_task() {
  mkdir -p "$HERDR_TASKS_ROOT/$1"
  printf '# %s\n' "$1" > "$HERDR_TASKS_ROOT/$1/TASK.md"
  printf '# %s\n%b' "$1" "$2" > "$HERDR_TASKS_ROOT/$1/ACTIONS.md"
}
mk_task t-done '- **✅ 1 done**\n'
mk_task t-wait '- **⏳ 2 waiting**\n- **✅ 1 done**\n'
mk_task t-one '- **🟠 3 one**\n- **⏳ 2 w**\n'
mk_task t-busy '- **🔴 4 a**\n- **🟠 5 b**\n'
mk_task always-on '- **✅ 1 x**\n'
mk_task t-booked '- **✅ 1 x**\n'
touch -t 202001010000 "$HERDR_TASKS_ROOT"/t-*/ACTIONS.md "$HERDR_TASKS_ROOT"/t-*/TASK.md "$HERDR_TASKS_ROOT"/always-on/*.md
mkdir -p "$HERDR_TASKS_ROOT/t-booked/notes"; printf '2999-01-01T00:00:00Z\tx\n' > "$HERDR_TASKS_ROOT/t-booked/notes/wake-schedule.tsv"
out=$(TIDY_NOW="2026-12-22 0935" bash "$scripts/archive-candidates.sh")
[[ "$out" == *"nothing left: t-done ["* ]] && [[ "$out" == *"only waiting"*"t-wait ["* ]] && [[ "$out" == *"one reply closes it: t-one ["* ]]; check "archive: three buckets listed" $?
[[ "$out" != *t-busy* ]] && [[ "$out" != *always-on* ]] && [[ "$out" != *t-booked* ]]; check "archive: busy / always-on / booked left out" $?
[ -z "$(TIDY_NOW='2026-12-22 1000' bash "$scripts/archive-candidates.sh")" ]; check "archive: same slot -> silent" $?
[ -z "$(TIDY_NOW='2026-12-22 1335' bash "$scripts/archive-candidates.sh")" ]; check "archive: next slot, unchanged -> silent" $?
now=$(date +%s)
awk -F'\t' -v old=$((now - 700000 - 10000)) 'BEGIN{OFS="\t"} {$3=old; print}' "$HERDR_TASKS_ROOT/.archive-reported" > "$tmp/r" && mv "$tmp/r" "$HERDR_TASKS_ROOT/.archive-reported"
out=$(TIDY_NOW='2026-12-30 1000' bash "$scripts/archive-candidates.sh")
[[ "$out" == *"t-one ["* ]]; check "archive: listed again after 7 days" $?
sig=$(printf '%s' "$out" | grep -o 't-one \[[^]]*\]' | sed 's/.*\[\(.*\)\]/\1/')
awk -F'\t' -v old=$((now - 900000)) 'BEGIN{OFS="\t"} {$3=old; print}' "$HERDR_TASKS_ROOT/.archive-reported" > "$tmp/r" && mv "$tmp/r" "$HERDR_TASKS_ROOT/.archive-reported"
printf 't-one\t[%s]\tkept on purpose\n' "$sig" > "$HERDR_TASKS_ROOT/.archive-keep"
out=$(TIDY_NOW='2026-12-31 1000' bash "$scripts/archive-candidates.sh")
[[ "$out" != *t-one* ]]; check "archive: a keep line hides the task" $?
printf 't-one\t%s\tkept on purpose\n' "$sig" > "$HERDR_TASKS_ROOT/.archive-keep"
out=$(TIDY_NOW='2026-12-31 1335' bash "$scripts/archive-candidates.sh")
[[ "$out" != *t-one* ]]; check "archive: a keep line without brackets hides the task too" $?
touch -t 202001010000 "$HERDR_TASKS_ROOT/t-done/TASK.md"
printf -- '- **🔴 9 new**\n- **🔴 8 new2**\n' >> "$HERDR_TASKS_ROOT/t-done/ACTIONS.md"
out=$(TIDY_NOW='2027-01-01 1000' bash "$scripts/archive-candidates.sh")
[[ "$out" != *t-done* ]]; check "archive: a task with open items is not a candidate" $?

rm -rf "$HERDR_TASKS_ROOT"/* "$HERDR_TASKS_ROOT"/.archive-*; mkdir -p "$HERDR_TASKS_ROOT/tk/notes" "$tmp/repo"
git init -q -b main "$tmp/repo" && git -C "$tmp/repo" commit -q --allow-empty -m a
git -C "$tmp/repo" remote add origin https://github.com/o/r.git
git -C "$tmp/repo" update-ref refs/remotes/origin/main HEAD
git -C "$tmp/repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
printf '# tk\n' > "$HERDR_TASKS_ROOT/tk/TASK.md"
git -C "$tmp/repo" worktree add -q -b feat "$HERDR_TASKS_ROOT/tk/wt1" && git -C "$HERDR_TASKS_ROOT/tk/wt1" commit -q --allow-empty -m b
git -C "$tmp/repo" worktree add -q -b fresh "$HERDR_TASKS_ROOT/tk/fresh"
headsha=$(git -C "$HERDR_TASKS_ROOT/tk/wt1" rev-parse HEAD)
run_tidy() {
  (cd "$HERDR_TASKS_ROOT/tk" && mkdir -p ws && HERDR_TASK=tk HERDR_TASK_DIR="$HERDR_TASKS_ROOT/tk" WATCH_STATE_DIR="$HERDR_TASKS_ROOT/tk/ws" TIDY_NOW="$1" FAKE_RATE="${2:-4000}" FAKE_PR="MERGED $headsha" bash "$scripts/watch.common.d/tidy-tabs.sh")
}
out=$(run_tidy '2026-12-22 0935')
[[ "$out" == *"wt1 ["* ]] && [[ "$out" != *fresh* ]]; check "tidy: finished worktree listed, fresh checkout not" $?
[ -z "$(run_tidy '2026-12-22 0940')" ]; check "tidy: same slot -> silent" $?
[ -z "$(run_tidy '2026-12-22 1335')" ]; check "tidy: asked today -> not asked again" $?
tsig=$(printf '%s' "$out" | grep -o 'wt1 \[[^]]*\]' | sed 's/.*\[\(.*\)\]/\1/')
rm -f "$HERDR_TASKS_ROOT/tk/ws/tidy-tabs.asked"
printf 'wt1\t[%s]\tstill used\n' "$tsig" > "$HERDR_TASKS_ROOT/tk/notes/keep-tabs"
[ -z "$(run_tidy '2026-12-22 1735')" ]; check "tidy: a keep line [with brackets] hides it" $?
rm -f "$HERDR_TASKS_ROOT/tk/ws/tidy-tabs.asked" "$HERDR_TASKS_ROOT/tk/ws/tidy-tabs.slot"
printf 'wt1\t%s\tstill used\n' "$tsig" > "$HERDR_TASKS_ROOT/tk/notes/keep-tabs"
[ -z "$(run_tidy '2026-12-22 1736')" ]; check "tidy: a keep line without brackets hides it too" $?
rm -f "$HERDR_TASKS_ROOT/tk/notes/keep-tabs" "$HERDR_TASKS_ROOT/tk/ws/tidy-tabs.asked"
printf '2999-01-01T00:00:00Z\tx\n' > "$HERDR_TASKS_ROOT/tk/notes/wake-schedule.tsv"
[ -z "$(run_tidy '2026-12-23 0935')" ]; check "tidy: a booked wake-up -> silent" $?
rm -f "$HERDR_TASKS_ROOT/tk/notes/wake-schedule.tsv"
echo dirty > "$HERDR_TASKS_ROOT/tk/wt1/f.txt"
[ -z "$(run_tidy '2026-12-23 1335')" ]; check "tidy: a dirty worktree is not listed" $?
rm -f "$HERDR_TASKS_ROOT/tk/wt1/f.txt"
[ -z "$(run_tidy '2026-12-23 1735' 10)" ]; check "tidy: GraphQL quota low -> silent" $?

exit "$fails"
