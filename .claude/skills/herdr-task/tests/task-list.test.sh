#!/usr/bin/env bash
# Tests for task-list.sh with a fake `herdr` on PATH.
# Run: bash tests/task-list.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/task-list.sh"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() { # <agents json>
  tmp=$(mktemp -d)
  tmps+=("$tmp")
  export HERDR_TASKS_ROOT="$tmp/tasks" FAKE_AGENTS="$1"
  mkdir -p "$tmp/bin" "$HERDR_TASKS_ROOT/t1"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
case "$1 $2" in
  "workspace list") echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"t1","tokens":{"repos":"bqls agy"}}]}}' ;;
  "tab list") echo '{"result":{"tabs":[{"tab_id":"tt","label":"task"},{"tab_id":"tb","label":"bqls"},{"tab_id":"ta","label":"agy"}]}}' ;;
  "pane list") echo '{"result":{"panes":[{"pane_id":"pt","tab_id":"tt","agent":"claude"},{"pane_id":"pb","tab_id":"tb"},{"pane_id":"pa","tab_id":"ta"}]}}' ;;
  "agent list") printf '%s\n' "$FAKE_AGENTS" ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$PATH"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

tab=$'\t'

# 1. Nothing blocked: the line is as before.
setup '{"result":{"agents":[{"pane_id":"pt","tab_id":"tt","agent_status":"idle"},{"pane_id":"pb","tab_id":"tb","agent_status":"working"},{"pane_id":"pa","tab_id":"ta","agent_status":"done"}]}}'
out=$(bash "$script" 2> /dev/null)
check "none blocked: exit 0" $?
[ "$out" = "t1${tab}w1${tab}coordinator=idle${tab}bqls agy" ]; check "none blocked: line unchanged" $?

# 2. A repo tab blocked on a prompt (an approval, a trust dialog) is listed by label.
setup '{"result":{"agents":[{"pane_id":"pt","tab_id":"tt","agent_status":"idle"},{"pane_id":"pb","tab_id":"tb","agent_status":"blocked"},{"pane_id":"pa","tab_id":"ta","agent_status":"blocked"}]}}'
out=$(bash "$script" 2> /dev/null)
[ "$out" = "t1${tab}w1${tab}coordinator=idle${tab}bqls agy${tab}blocked=bqls,agy" ]; check "blocked: tabs listed" $?

# 3. A blocked coordinator is already in coordinator=; it is not repeated.
setup '{"result":{"agents":[{"pane_id":"pt","tab_id":"tt","agent_status":"blocked"}]}}'
out=$(bash "$script" 2> /dev/null)
[ "$out" = "t1${tab}w1${tab}coordinator=blocked${tab}bqls agy" ]; check "coordinator blocked: not repeated" $?

exit "$fails"
