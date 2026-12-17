#!/usr/bin/env bash
# Tests for switch-agent.sh with a fake `herdr`. Run: bash tests/switch-agent.test.sh
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/switch-agent.sh"
fails=0
tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT
check() { if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

setup() { # <agent status>
  tmp=$(cd "$(mktemp -d)" && pwd -P)
  tmps+=("$tmp")
  export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config" HERDR_TASKS_ROOT="$tmp/tasks"
  export FAKE_LOG="$tmp/herdr.log" FAKE_AGENT="$tmp/agent" FAKE_STATUS="${1:-idle}"
  unset FAKE_NOEXIT FAKE_START_FAIL FAKE_START_RUNS FAKE_WAIT_FAIL FAKE_LIST_FAIL
  mkdir -p "$tmp/bin" "$HOME" "$XDG_CONFIG_HOME/herdr-task" "$HERDR_TASKS_ROOT/t/repo-1"
  : > "$FAKE_LOG"; : > "$FAKE_AGENT"
  printf 'sub_agent=codex\n' > "$XDG_CONFIG_HOME/herdr-task/config"
  cat > "$HERDR_TASKS_ROOT/t/TASK.md" <<MD
# t
## Repos
- \`repo#1\`: /x/repo (branch: \`b\`, base: \`main\`) — working
- \`other\`: /x/other (branch: \`o\`, base: \`main\`, agent: codex)
MD
  export FAKE_PANE_CWD="$HERDR_TASKS_ROOT/t/repo-1"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_LOG"
case "$1 $2" in
  "pane get") printf '{"result":{"pane":{"pane_id":"%s","cwd":"%s"}}}\n' "$3" "$FAKE_PANE_CWD" ;;
  "agent list") [ -n "${FAKE_LIST_FAIL:-}" ] && exit 1; if [ -e "$FAKE_AGENT" ]; then printf '{"result":{"agents":[{"pane_id":"p1","agent":"claude","agent_status":"%s"}]}}\n' "$FAKE_STATUS"; else echo '{"result":{"agents":[]}}'; fi ;;
  "pane send-text") ;;
  "agent send-keys") [ -z "${FAKE_NOEXIT:-}" ] && rm -f "$FAKE_AGENT" ;;
  "agent start") [ -n "${FAKE_START_RUNS:-}" ] && : > "$FAKE_AGENT"; if [ -n "${FAKE_START_FAIL:-}" ]; then echo '{"error":{"code":"x"}}'; else echo '{}'; fi ;;
  "agent wait") [ -n "${FAKE_WAIT_FAIL:-}" ] && exit 1; exit 0 ;;
  "pane read") : ;;
  *) echo '{}' ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$PATH"
}
md() { cat "$HERDR_TASKS_ROOT/t/TASK.md"; }

# 1. An idle claude tab moves to codex: /exit, the TASK.md record, the new start.
setup idle
bash "$script" p1 t-repo-1 > /dev/null 2>&1
check "idle: exit 0" $?
grep -q '^pane send-text p1 /exit' "$FAKE_LOG" && grep -q '^agent send-keys p1 enter' "$FAKE_LOG"; check "idle: /exit sent" $?
grep -q 'agent: codex) — working' <(md); check "idle: recorded in the line, status text kept" $?
grep -q '^agent start t-repo-1 --kind codex --pane p1' "$FAKE_LOG"; check "idle: codex started" $?

# 2. Working / blocked tabs are left alone.
for st in working blocked; do
  setup $st
  bash "$script" p1 t-repo-1 > /dev/null 2>&1
  [ $? -eq 4 ] && ! grep -q 'send-keys' "$FAKE_LOG" && ! grep -q 'agent: codex' <(md | head -3 | sed -n 3p); check "$st: exit 4, nothing touched" $?
done

# 3. The pick being claude changes nothing.
setup idle
printf 'sub_agent=codex\nsub_share_target=0\n' > "$XDG_CONFIG_HOME/herdr-task/config"
bash "$script" p1 t-repo-1 > /dev/null 2>&1
[ $? -eq 3 ] && ! grep -q 'send-keys' "$FAKE_LOG"; check "pick claude: exit 3, nothing touched" $?

# 4. The coordinator (cwd = the task dir) and a tab already on codex are not switched.
setup idle
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/t" bash "$script" p1 t-task > /dev/null 2>&1
[ $? -eq 2 ] && ! grep -q 'send-keys' "$FAKE_LOG"; check "coordinator: exit 2" $?
setup idle
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/t/other" bash "$script" p1 t-other > /dev/null 2>&1
[ $? -eq 3 ] && ! grep -q 'send-keys' "$FAKE_LOG"; check "already codex: exit 3" $?

# 5. A claude that will not exit, or a codex that will not start: record put back.
setup idle
FAKE_NOEXIT=1 bash "$script" p1 t-repo-1 > /dev/null 2>&1
[ $? -eq 1 ] && ! grep -q 'agent: codex) — working' <(md); check "no exit: exit 1, record restored" $?
setup idle
FAKE_START_FAIL=1 bash "$script" p1 t-repo-1 > /dev/null 2>&1
[ $? -eq 1 ] && ! grep -q 'agent: codex) — working' <(md); check "start fails: exit 1, record restored" $?

# 5b. A codex that runs but never reaches idle keeps its record; a failing agent list is not "gone".
setup idle
FAKE_START_RUNS=1 FAKE_WAIT_FAIL=1 bash "$script" p1 t-repo-1 > /dev/null 2>&1
[ $? -eq 1 ] && grep -q 'agent: codex) — working' <(md); check "codex running but not idle: record kept" $?
setup idle
FAKE_LIST_FAIL=1 bash "$script" p1 t-repo-1 > /dev/null 2>&1
[ $? -eq 4 ] && ! grep -q 'send-keys' "$FAKE_LOG"; check "agent list fails: nothing touched" $?

# 6. Args after -- reach the new agent.
setup idle
bash "$script" p1 t-repo-1 -- --add-dir /x > /dev/null 2>&1
grep -q '^agent start .*--add-dir /x' "$FAKE_LOG"; check "args after -- passed" $?

# 7. A name herdr would reject (too long, upper case) stops before the Claude is exited.
setup idle
bash "$script" p1 some-long-task-name-with-a-long-tab-label > /dev/null 2>&1
[ $? -eq 2 ] && ! grep -q 'send-keys' "$FAKE_LOG"; check "name over 32 chars: exit 2, nothing sent" $?
setup idle
bash "$script" p1 Bad_Name > /dev/null 2>&1
[ $? -eq 2 ] && ! grep -q 'send-keys' "$FAKE_LOG"; check "upper case name: exit 2, nothing sent" $?

exit "$fails"
