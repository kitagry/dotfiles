#!/usr/bin/env bash
# Tests for review-pane.sh with a fake `herdr` on PATH.
# Run: bash tests/review-pane.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/review-pane.sh"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() {
  tmp=$(cd "$(mktemp -d)" && pwd -P)
  tmps+=("$tmp")
  export HOME="$tmp/home" HERDR_TASKS_ROOT="$tmp/tasks" HERDR_TASK=t1 HERDR_TASK_DIR="$tmp/tasks/t1"
  export FAKE_HERDR_LOG="$tmp/herdr.log"
  : > "$FAKE_HERDR_LOG"
  mkdir -p "$tmp/bin" "$HOME" "$HERDR_TASK_DIR/repo"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_HERDR_LOG"
case "$1 $2" in
  "pane get") printf '{"result":{"pane":{"pane_id":"%s","cwd":"%s/repo","tab_id":"t2"}}}\n' "$3" "$HERDR_TASK_DIR" ;;
  "pane split") echo '{"result":{"pane":{"pane_id":"p9"}}}' ;;
  "agent start") echo '{}' ;;
  "agent wait") exit 0 ;;
  *) echo '{}' ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$PATH"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

# 1. open splits the sub agent's pane to the right in the same cwd and starts claude there.
setup
out=$(bash "$script" open p2 t1-repo 2> /dev/null)
check "open: exit 0" $?
[ "$out" = "REVIEW_PANE_ID=p9" ]; check "open: prints the new pane" $?
grep -qxF "pane split p2 --direction right --cwd $HERDR_TASK_DIR/repo --env HERDR_TASK=t1 --env HERDR_TASK_DIR=$HERDR_TASK_DIR --no-focus" "$FAKE_HERDR_LOG"
check "open: split right in the pane's cwd, no focus" $?
grep -qx 'agent start t1-repo-review --kind claude --pane p9' "$FAKE_HERDR_LOG"; check "open: claude started as <name>-review" $?

# 2. A failed claude start closes the pane it opened.
setup
sed -i.bak 's/"agent start") echo .{}. ;;/"agent start") echo "{\\"error\\":{\\"code\\":\\"x\\"}}" ;;/' "$tmp/bin/herdr"
bash "$script" open p2 t1-repo > /dev/null 2>&1
[ $? -eq 1 ]; check "open failed: exit 1" $?
grep -qx 'pane close p9' "$FAKE_HERDR_LOG"; check "open failed: pane closed" $?

# 3. close closes the review pane.
setup
bash "$script" close p9 > /dev/null 2>&1
check "close: exit 0" $?
grep -qx 'pane close p9' "$FAKE_HERDR_LOG"; check "close: pane closed" $?

# 4. Bad usage.
setup
bash "$script" open p2 > /dev/null 2>&1
[ $? -eq 2 ]; check "usage: exit 2" $?

setup
export XDG_CONFIG_HOME="$HOME/.config"
mkdir -p "$XDG_CONFIG_HOME/herdr-task"
printf 'primary_agent=codex\nsub_agent=codex\n' > "$XDG_CONFIG_HOME/herdr-task/config"
bash "$script" open p2 t1-repo >/dev/null 2>&1
grep -q 'agent start t1-repo-review --kind codex' "$FAKE_HERDR_LOG"
check "primary review uses codex" $?
: > "$FAKE_HERDR_LOG"
! AGENT_USAGE_NOW=bad bash "$script" open p2 t1-repo >/dev/null 2>&1 && [ ! -s "$FAKE_HERDR_LOG" ]
check "picker failure before split" $?

exit "$fails"
