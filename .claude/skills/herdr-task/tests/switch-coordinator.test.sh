#!/usr/bin/env bash
# Tests for switch-coordinator.sh with a fake `herdr`. Run: bash tests/switch-coordinator.test.sh
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/switch-coordinator.sh"
fails=0
tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT
check() { if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

setup() { # <status> <current agent>
  tmp=$(cd "$(mktemp -d)" && pwd -P)
  tmps+=("$tmp")
  export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config" HERDR_TASKS_ROOT="$tmp/tasks"
  export FAKE_LOG="$tmp/herdr.log" FAKE_AGENT="$tmp/agent" FAKE_STATUS="${1:-idle}" FAKE_KIND="${2:-claude}"
  unset FAKE_NOEXIT FAKE_START_FAIL FAKE_START_RUNS
  mkdir -p "$tmp/bin" "$HOME" "$XDG_CONFIG_HOME/herdr-task" "$HERDR_TASKS_ROOT/tk"
  : > "$FAKE_LOG"; : > "$FAKE_AGENT"
  printf 'sub_agent=codex\n' > "$XDG_CONFIG_HOME/herdr-task/config"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_LOG"
case "$1 $2" in
  "workspace list") echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"tk"}]}}' ;;
  "tab list") echo '{"result":{"tabs":[{"tab_id":"w1:t1","label":"task"}]}}' ;;
  "pane list") echo '{"result":{"panes":[{"pane_id":"p1","tab_id":"w1:t1","label":"","agent":"claude"}]}}' ;;
  "pane get") printf '{"result":{"pane":{"pane_id":"p1","cwd":"%s/tk"}}}\n' "$HERDR_TASKS_ROOT" ;;
  "agent list") if [ -e "$FAKE_AGENT" ]; then printf '{"result":{"agents":[{"pane_id":"p1","agent":"%s","agent_status":"%s"}]}}\n' "$FAKE_KIND" "$FAKE_STATUS"; else echo '{"result":{"agents":[]}}'; fi ;;
  "pane send-text") ;;
  "pane read") : ;;
  "agent send-keys") [ -z "${FAKE_NOEXIT:-}" ] && rm -f "$FAKE_AGENT" ;;
  "agent start") [ -n "${FAKE_START_RUNS:-}" ] && : > "$FAKE_AGENT"; if [ -n "${FAKE_START_FAIL:-}" ]; then echo '{"error":{"code":"x"}}'; else echo '{}'; fi ;;
  "agent wait") exit 0 ;;
  "agent prompt") echo '{"result":{}}' ;;
  *) echo '{}' ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/bin/codex"; chmod +x "$tmp/bin/codex"  # the script checks that codex exists
  export PATH="$tmp/bin:$PATH"
}
rec() { cat "$HERDR_TASKS_ROOT/tk/.coordinator-agent" 2> /dev/null; }

# 1. An idle Claude coordinator moves to codex: /exit, the record, the codex start with the tasks root.
setup idle claude
bash "$script" tk > /dev/null 2>&1
check "idle: exit 0" $?
grep -q '^pane send-text p1 /exit' "$FAKE_LOG" && grep -q '^agent send-keys p1 enter' "$FAKE_LOG"; check "idle: /exit sent" $?
[ "$(rec)" = codex ]; check "idle: recorded" $?
grep -q "^agent start tk-task --kind codex --pane p1 .*--add-dir $HERDR_TASKS_ROOT" "$FAKE_LOG"; check "idle: codex started with the tasks root" $?
grep -q '^agent prompt p1 .*コーディネーター' "$FAKE_LOG"; check "idle: role instruction sent" $?

# 2. Working / blocked: nothing is touched.
for st in working blocked; do
  setup $st claude
  bash "$script" tk > /dev/null 2>&1
  [ $? -eq 4 ] && ! grep -q 'send-keys' "$FAKE_LOG" && [ -z "$(rec)" ]; check "$st: exit 4, nothing touched" $?
done

# 3. Already codex: exit 3. No coordinator pane / bad name: exit 2.
setup idle codex
bash "$script" tk > /dev/null 2>&1
[ $? -eq 3 ] && ! grep -q 'send-keys' "$FAKE_LOG"; check "already codex: exit 3" $?
setup idle claude
bash "$script" some-long-task-name-with-many-words-x > /dev/null 2>&1
[ $? -eq 2 ] && ! grep -q 'send-keys' "$FAKE_LOG"; check "long name: exit 2, nothing sent" $?

# 4. The old agent will not exit: the record is put back.
setup idle claude
FAKE_NOEXIT=1 SWITCH_EXIT_WAIT=2 bash "$script" tk > /dev/null 2>&1
[ $? -eq 1 ] && [ -z "$(rec)" ]; check "no exit: exit 1, record restored" $?

# 5. The new agent does not start: the record is put back.
setup idle claude
FAKE_START_FAIL=1 bash "$script" tk > /dev/null 2>&1
[ $? -eq 1 ] && [ -z "$(rec)" ]; check "start fails: exit 1, record restored" $?

# 6. Back to Claude: the record is removed and Claude resumes.
setup idle codex
echo codex > "$HERDR_TASKS_ROOT/tk/.coordinator-agent"
bash "$script" tk --agent claude > /dev/null 2>&1
[ $? -eq 0 ] && [ "$(rec)" = claude ] && grep -q '^agent start tk-task --kind claude --pane p1 -- --continue' "$FAKE_LOG"; check "back to claude (explicit record)" $?

setup idle claude
echo primary_agent=codex >> "$XDG_CONFIG_HOME/herdr-task/config"
AGENT_USAGE_NOW=invalid bash "$script" tk >/dev/null 2>&1
[ $? -ne 0 ] && [ -z "$(rec)" ] && ! grep -q 'send-keys' "$FAKE_LOG"
check "primary: check picker before switching" $?

exit "$fails"
