#!/usr/bin/env bash
set -euo pipefail
command -v fish >/dev/null || exit 0
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" HERDR_ENV=1 HERDR_PANE_ID=p HERDR_WORKSPACE_ID=w
export HERDR_TASKS_ROOT="$HOME/tasks" PATH="$tmp/bin:$PATH" TERM=xterm
unset HERDR_ACTIONS_CREATING HERDR_TASK HERDR_TASK_DIR
scripts="$HOME/.claude/skills/herdr-task/scripts"
master="$HOME/go/src/github.com/kitagry/master"
mkdir -p "$scripts" "$master/bin" "$HERDR_TASKS_ROOT/t" "$tmp/bin"
touch "$HERDR_TASKS_ROOT/t/ACTIONS.md" "$HERDR_TASKS_ROOT/t/TASK.md"
cp "$repo/.claude/skills/herdr-task/scripts/actions-restore.py" "$scripts/"
cat >"$tmp/bin/herdr" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
  'pane list'|'pane get')
    label=${LABEL-ACTIONS}
    if [ -n "${LATE:-}" ] && [ ! -e "$HOME/late" ]; then touch "$HOME/late"; label=""; fi
    pane=$(printf '{"workspace_id":"w","tab_id":"tab","label":"%s","pane_id":"p","terminal_id":"term","cwd":"%s"}' "$label" "$PWD")
    echo "{\"result\":{\"pane\":$pane,\"panes\":[$pane]}}";;
  'workspace list') printf '{"result":{"workspaces":[{"workspace_id":"w","label":"%s"}]}}' "${WS-t}";;
  'tab list') printf '{"result":{"tabs":[{"workspace_id":"w","tab_id":"tab","label":"%s"}]}}' "${TAB-task}";;
  'pane process-info') printf '{"result":{"process_info":{"shell_pid":%s,"foreground_process_group_id":%s,"foreground_processes":[{"name":"%s","pid":%s}]}}}' "${SHELL_PID-42}" "${SHELL_PID-42}" "${FG-fish}" "${SHELL_PID-42}";;
  *) echo "unexpected $*" >>"$HOME/unexpected"; exit 1;;
esac
STUB
cat >"$scripts/actions-view.sh" <<'STUB'
#!/bin/sh
echo "task:$1" >>"$HOME/viewed"
STUB
printf '#!/bin/sh\necho master >>"$HOME/viewed"\n' >"$master/bin/actions-pane.sh"
chmod +x "$tmp/bin/herdr" "$scripts/actions-view.sh" "$master/bin/actions-pane.sh"
cd "$HERDR_TASKS_ROOT/t"
export SNIPPET="$repo/.config/fish/conf.d/herdr-task.fish"
prompt() {
  fish --no-config -i -c 'set -gx SHELL_PID $fish_pid; source $SNIPPET; emit fish_prompt; emit fish_prompt; true'
}
LATE=1 prompt
grep -qxF "task:$PWD/ACTIONS.md" "$HOME/viewed"
HERDR_ACTIONS_CREATING=1 prompt
LABEL=other prompt
TAB=other prompt
WS=other prompt
[ "$(wc -l <"$HOME/viewed")" -eq 1 ]
cd "$master"
WS=master TAB=1 prompt
grep -qx master "$HOME/viewed"
[ "$(wc -l <"$HOME/viewed")" -eq 2 ]
cd "$HERDR_TASKS_ROOT/t"
# A real terminal checks that the first prompt event runs without an explicit emit.
python3 - <<'CHECK'
import os
import pty
import select
import time

pid, fd = pty.fork()
if pid == 0:
    os.environ["SHELL_PID"] = str(os.getpid())
    os.execlp("fish","fish","--no-config","-i","-C","source $SNIPPET")
try:
    deadline = time.monotonic()+8
    while time.monotonic()<deadline:
        if len(open(os.environ["HOME"]+"/viewed").readlines())==3:
            break
        if select.select([fd],[],[],0.1)[0]:
            data = os.read(fd,4096)
            if b"\x1b[0c" in data:
                os.write(fd,b"\x1b[?1;2c")
    else:
        raise SystemExit("fish did not restore the viewer")
finally:
    os.close(fd)
    os.waitpid(pid,0)
CHECK
watch="$repo/.claude/skills/herdr-task/scripts/watch-tick.sh"
export WATCH_COMMON_DIR="$tmp/no-common"
bash "$watch"
bash "$watch"
[ "$(grep -c ACTIONS "$HERDR_TASKS_ROOT/.inbox")" -eq 1 ]
FG=yourturn SHELL_PID=50 bash "$watch"
SHELL_PID=50 bash "$watch"
[ "$(grep -c ACTIONS "$HERDR_TASKS_ROOT/.inbox")" -eq 1 ]
[ ! -e "$HOME/unexpected" ]
echo 'ok actions restore'
