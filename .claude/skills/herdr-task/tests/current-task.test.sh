#!/usr/bin/env bash
# Tests for finding the current task when herdr restored the session and the
# panes lost HERDR_TASK / HERDR_TASK_DIR: task-env.sh, and task-report.sh
# reaching the coordinator. A fake `herdr` on PATH has workspace w1 "t1" (tab
# "task" with the coordinator pane w1:p1, tab "dotfiles" with pane w1:p3),
# w2 "master" and w3 "Bad Label". HERDR_TASKS_ROOT is a scratch dir, so the
# real ~/tasks/.inbox and panes are never touched.
# Run: bash tests/current-task.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
scripts="$here/../scripts"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() {
  tmp=$(mktemp -d)
  tmps+=("$tmp")
  export HERDR_TASKS_ROOT="$tmp/tasks" FAKE_HERDR_LOG="$tmp/herdr.log"
  unset CODEX_THREAD_ID FAKE_AGENTS HERDR_TASK HERDR_TASK_DIR HERDR_WORKSPACE_ID HERDR_PANE_ID FAKE_HERDR_FAIL
  : > "$FAKE_HERDR_LOG"
  mkdir -p "$tmp/bin" "$HERDR_TASKS_ROOT/t1" "$HERDR_TASKS_ROOT/Bad Label"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
[ -n "${FAKE_HERDR_FAIL:-}" ] && { echo "fake herdr: no server" >&2; exit 1; }
case "$1 $2" in
  "workspace list") echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"t1"},{"workspace_id":"w2","label":"master"},{"workspace_id":"w3","label":"Bad Label"}]}}' ;;
  "tab list") echo '{"result":{"tabs":[{"tab_id":"w1:t1","label":"task"},{"tab_id":"w1:t2","label":"dotfiles"}]}}' ;;
  "pane list") echo '{"result":{"panes":[{"pane_id":"w1:p1","tab_id":"w1:t1","label":"","agent":"claude"},{"pane_id":"w1:p3","tab_id":"w1:t2","label":""}]}}' ;;
  "agent list") if [ -n "${FAKE_AGENTS:-}" ]; then echo "$FAKE_AGENTS"; exit; fi; echo '{"result":{"agents":[{"pane_id":"w1:p1","agent_status":"working"}]}}' ;;
  "pane read") printf '%s\n' "${FAKE_SCREEN:-}" ;;
  "agent prompt") printf '%s\n' "$*" >> "$FAKE_HERDR_LOG" ;;
  *) echo "fake herdr: unexpected $*" >&2; exit 1 ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$PATH"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

# Runs task-env.sh; sets $code, $out and $err.
task_env() {
  out=$(bash "$scripts/task-env.sh" 2> "$tmp/stderr")
  code=$?
  err=$(cat "$tmp/stderr")
}

# 1. HERDR_TASK is set: used as is, with its HERDR_TASK_DIR; herdr is not asked.
setup
export FAKE_HERDR_FAIL=1 HERDR_TASK=t1 HERDR_TASK_DIR=/somewhere/t1
task_env
check "set: exit 0" $code
[ "$out" = "$(printf 'HERDR_TASK=t1\nHERDR_TASK_DIR=/somewhere/t1')" ]; check "set: kept as is" $?
export HERDR_TASK_DIR=
task_env
[ "$out" = "$(printf 'HERDR_TASK=t1\nHERDR_TASK_DIR=%s/t1' "$HERDR_TASKS_ROOT")" ]; check "set without dir: dir from the tasks root" $?

# 2. HERDR_TASK lost: the workspace label names the task when its dir exists.
setup
export HERDR_WORKSPACE_ID=w1
task_env
check "lost: exit 0" $code
[ "$out" = "$(printf 'HERDR_TASK=t1\nHERDR_TASK_DIR=%s/t1' "$HERDR_TASKS_ROOT")" ]; check "lost: from the workspace label" $?
export HERDR_TASK_DIR=/somewhere/other
task_env
[ "$out" = "$(printf 'HERDR_TASK=t1\nHERDR_TASK_DIR=%s/t1' "$HERDR_TASKS_ROOT")" ]; check "lost with a leftover dir: dir follows the label" $?

# 3. Not a task: no output, exit 1, nothing on stderr (fish runs it at start-up).
for ws in w2 w3 w9; do
  setup
  export HERDR_WORKSPACE_ID=$ws
  task_env
  [ "$code" -eq 1 ] && [ -z "$out$err" ]; check "no task ($ws): exit 1, silent" $?
done
setup
task_env
[ "$code" -eq 1 ] && [ -z "$out$err" ]; check "outside herdr: exit 1, silent" $?
setup
export HERDR_WORKSPACE_ID=w1 FAKE_HERDR_FAIL=1
task_env
[ "$code" -eq 1 ] && [ -z "$out$err" ]; check "herdr fails: exit 1, silent" $?

# 4. task-report.sh with HERDR_TASK lost still reaches the coordinator.
setup
HERDR_WORKSPACE_ID=w1 HERDR_PANE_ID=w1:p3 bash "$scripts/task-report.sh" "hello" > /dev/null 2>&1
check "report, lost: exit 0" $?
grep -qx 'agent prompt w1:p1 \[dotfiles\] hello' "$FAKE_HERDR_LOG"; check "report, lost: sent to the coordinator" $?

# 5. task-report.sh outside a task: an error, nothing sent.
setup
err=$(HERDR_WORKSPACE_ID=w2 HERDR_PANE_ID=w2:p1 bash "$scripts/task-report.sh" "hello" 2>&1 > /dev/null)
[ $? -ne 0 ]; check "report, no task: fails" $?
grep -q 'not inside a task pane' <<< "$err"; check "report, no task: says why" $?
[ ! -s "$FAKE_HERDR_LOG" ] && [ ! -e "$HERDR_TASKS_ROOT/.inbox" ]; check "report, no task: nothing sent" $?

setup
export HERDR_WORKSPACE_ID=w1 HERDR_PANE_ID=w1:p3
export FAKE_AGENTS='{"result":{"agents":[{"pane_id":"w1:p1","agent_status":"blocked"}]}}'
bash "$scripts/task-report.sh" blocked 2>/dev/null
code=$?
[[ $code == 4 && ! -s "$FAKE_HERDR_LOG" && ! -e "$HERDR_TASKS_ROOT/.inbox" ]]
check "blocked: exit 4 without delivery" $?

for state in working idle; do
  setup
  export HERDR_WORKSPACE_ID=w1 HERDR_PANE_ID=w1:p3
  export FAKE_AGENTS='{"result":{"agents":[{"pane_id":"w1:p1","agent_status":"'"$state"'"}]}}'
  FAKE_SCREEN="│ This session belongs to another organization" bash "$scripts/task-report.sh" $'one\ntwo' 2>/dev/null &&
    [ ! -s "$FAKE_HERDR_LOG" ] && [ "$(wc -l < "$HERDR_TASKS_ROOT/.inbox")" -eq 1 ] &&
    grep -Fq $'\tt1\t[dotfiles] one two' "$HERDR_TASKS_ROOT/.inbox"
  check "$state: organization dialog sends one flattened report to the inbox only" $?
  if [ "$state" = idle ]; then
    bash "$scripts/task-report.sh" "follow up" &&
      grep -Fxq 'agent prompt w1:p1 [dotfiles] follow up --wait --until working --timeout 20000' "$FAKE_HERDR_LOG"
    check "idle: wait for the coordinator to start working" $?
  fi
done

# A restored shell can carry another pane's entire environment.
setup
export HERDR_TASK=other HERDR_PANE_ID=w9:p1 HERDR_WORKSPACE_ID=w9 CODEX_THREAD_ID=thread
export FAKE_AGENTS='{"result":{"agents":[{"agent":"codex","agent_session":{"value":"thread"},"pane_id":"w1:p1","workspace_id":"w1","cwd":"'"$HERDR_TASKS_ROOT"'/t1"}]}}'
bash "$scripts/task-report.sh" restored && grep -q $'\tt1\trestored$' "$HERDR_TASKS_ROOT/.inbox"
check "session beats stale pane, workspace and task" $?
notice=$(bash "$scripts/task-report.sh" progress 2>&1)
[[ "$notice" == *承認済み* && "$notice" == *'[consult]'* ]]
check "existing coordinator gets continuation guidance locally" $?
bash "$scripts/task-report.sh" '[consult] decision' 2>/dev/null &&
  grep -qF $'\tt1\t[consult] decision' "$HERDR_TASKS_ROOT/.inbox" &&
  ! grep -q '承認済み' "$HERDR_TASKS_ROOT/.inbox"
check "consult prefix reaches inbox without guidance" $?
( source "$scripts/lib.sh"; coordinator_role_prompt t1 ) | grep -F '[consult]' | grep -q '承認済み'
check "coordinator prompt distinguishes consultations" $?
export HERDR_TASK=t1 HERDR_PANE_ID=w1:p1 HERDR_WORKSPACE_ID=w1
for bad in "$(echo "$FAKE_AGENTS" | jq '.result.agents=[]')" "$(echo "$FAKE_AGENTS" | jq '.result.agents += .result.agents')" "$(echo "$FAKE_AGENTS" | jq '.result.agents[0].cwd="/other"')"; do
  FAKE_AGENTS="$bad" bash "$scripts/task-report.sh" wrong 2>/dev/null
  [ $? -ne 0 ] && ! grep -q wrong "$HERDR_TASKS_ROOT/.inbox"
  check "unknown, duplicated or misplaced session cannot report" $?
done

exit "$fails"
