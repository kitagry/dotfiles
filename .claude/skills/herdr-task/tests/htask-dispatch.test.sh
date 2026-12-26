#!/usr/bin/env bash
set -euo pipefail

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
ln -s "$scripts" "linked scripts"
export HOME="$tmp" PATH="$tmp:$PATH" HERDR_TASK_SCRIPTS_DIR=stale
export HERDR_TASKS_ROOT="$tmp/tasks" WATCH_SCHEDULER=invalid NOTEBOOK_DIR="$tmp"
unset HERDR_PANE_ID HERDR_WORKSPACE_ID CODEX_THREAD_ID YOURTURN_REPLY_STATUS
cat > htask <<'FAKE'
#!/usr/bin/env bash
if [ "$1" = version ]; then
  echo "htask $TEST_VERSION"
  exit 0
fi
printf '%s\0' "$HERDR_TASK_SCRIPTS_DIR" "$@"
exit 42
FAKE
chmod +x htask

verify() {
  local script="linked scripts/$1.sh" rc=0
  shift
  TEST_VERSION=0.5.0 bash "$script" --bad >actual 2>err || rc=$?
  [ "$rc" -eq 1 ] && [ ! -s actual ] && grep -Fq 'mise up github:kitagry/htask' err || {
    echo "FAIL $script accepts an old htask or lacks update instructions"
    exit 1
  }
  rc=0
  TEST_VERSION=0.6.0 bash "$script" --flag "" $'a b\nc' '*' >actual || rc=$?
  printf '%s\0' "$tmp/linked scripts" "$@" --flag "" $'a b\nc' '*' >expected
  [ "$rc" -eq 42 ] && cmp expected actual || {
    echo "FAIL $script dispatch"
    exit 1
  }
  echo "ok   $script"
}

verify watch-tick watch tick
verify install-watch watch install
verify uninstall-watch watch uninstall
verify note note
verify reply-state reply-state
verify task-report report
