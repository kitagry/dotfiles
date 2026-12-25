#!/usr/bin/env bash
# Tests for start-agent.sh / start-claude-agent.sh with a fake `herdr` on PATH.
# Run: bash tests/start-agent.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
scripts="$here/../scripts"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() {
  tmp=$(cd "$(mktemp -d)" && pwd -P)
  tmps+=("$tmp")
  export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config" HERDR_TASKS_ROOT="$tmp/tasks"
  export FAKE_HERDR_LOG="$tmp/herdr.log" FAKE_PANE_TEXT="$tmp/pane.txt"
  : > "$FAKE_HERDR_LOG"
  : > "$FAKE_PANE_TEXT"
  mkdir -p "$tmp/bin" "$HOME" "$HERDR_TASKS_ROOT"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_HERDR_LOG"
case "$1 $2" in
  "agent start") echo '{}' ;;
  "pane get") printf '{"result":{"pane":{"pane_id":"%s","cwd":"%s"}}}\n' "$3" "${FAKE_PANE_CWD:-/w/repo}" ;;
  # FAKE_WAIT_STATE: the state the agent is in; wait succeeds only if it is asked for.
  "agent wait") case " $* " in *" --until ${FAKE_WAIT_STATE:-idle} "*) exit 0 ;; *) exit 1 ;; esac ;;
  "pane read") cat "$FAKE_PANE_TEXT" ;;
  *) echo '{}' ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$PATH"
}

set_sub() { # <value>
  mkdir -p "$XDG_CONFIG_HOME/herdr-task"
  printf '# machine-local\nsub_agent=%s\n' "$1" > "$XDG_CONFIG_HOME/herdr-task/config"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

started() { # the `herdr agent start` line
  grep '^agent start ' "$FAKE_HERDR_LOG"
}

# 1. The default is claude, with no extra args.
setup
bash "$scripts/start-agent.sh" p1 t-a > /dev/null 2>&1
check "default: exit 0" $?
[ "$(started)" = "agent start t-a --kind claude --pane p1" ]; check "default: kind claude" $?

# 2. claude --continue and pass-through args keep their order.
setup
bash "$scripts/start-agent.sh" p1 t-a --agent claude --continue -- --model sonnet > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind claude --pane p1 -- --continue --model sonnet" ]; check "claude: --continue + args" $?

# 3. claude rejects --mcp-config / --settings (the fish wrapper injects them).
setup
bash "$scripts/start-agent.sh" p1 t-a -- --settings '{}' > /dev/null 2>&1
[ $? -eq 2 ]; check "claude: --settings rejected" $?
[ -z "$(started)" ]; check "claude: nothing started" $?

# 4. agy starts in auto mode (decision A), --continue is -c.
setup
bash "$scripts/start-agent.sh" p1 t-a --agent agy --continue -- --model gemini-4-neon-high > /dev/null 2>&1
check "agy: exit 0" $?
started | grep -qF -- "-- --mode auto -c --settings " && started | grep -q -- "--model gemini-4-neon-high$"; check "agy: --mode auto -c" $?
# Only the report and the note pass agy's approval, for this session (~/.gemini is not written).
settings=$(started | sed -n 's/.* --settings \({.*}\) --model .*/\1/p')
allow=$(printf '%s' "$settings" | jq -r '.permissions.allow[]' 2>/dev/null)
abs=$(cd "$scripts" && pwd)
grep -qxF "command($abs/task-report.sh)" <<< "$allow" && grep -qxF "command($abs/note.sh)" <<< "$allow"; check "agy: allows task-report.sh / note.sh by absolute path" $?
grep -qxF "command(~/.claude/skills/herdr-task/scripts/task-report.sh)" <<< "$allow"; check "agy: allows the ~ form too" $?
[ "$(grep -c . <<< "$allow")" -eq 4 ]; check "agy: nothing else allowed" $?

# 5. An explicit --mode replaces the default one.
setup
bash "$scripts/start-agent.sh" p1 t-a --agent agy -- --mode plan > /dev/null 2>&1
started | grep -q -- "-- --settings .* --mode plan$" && ! started | grep -q -- "--mode auto"; check "agy: explicit --mode wins" $?

# 6. agy may get --settings (only the claude wrapper injects it); it then replaces ours.
setup
bash "$scripts/start-agent.sh" p1 t-a --agent agy -- --settings '{}' > /dev/null 2>&1
check "agy: --settings allowed" $?
[ "$(started | grep -o -- '--settings' | wc -l | tr -d ' ')" -eq 1 ]; check "agy: own --settings replaces ours" $?

# 7. codex: workspace-write sandbox + network, ask only on-request; --continue is `resume --last`.
setup
bash "$scripts/start-agent.sh" p1 t-a --agent codex > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind codex --pane p1 -- --sandbox workspace-write -c sandbox_workspace_write.network_access=true --ask-for-approval on-request" ]
check "codex: approval defaults" $?
setup
bash "$scripts/start-agent.sh" p1 t-a --agent codex --continue > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind codex --pane p1 -- resume --last --sandbox workspace-write -c sandbox_workspace_write.network_access=true --ask-for-approval on-request" ]
check "codex: --continue is resume --last" $?

# 8. Explicit sandbox / approval flags replace the codex defaults.
setup
bash "$scripts/start-agent.sh" p1 t-a --agent codex -- -s read-only > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind codex --pane p1 -- -s read-only" ]; check "codex: explicit sandbox wins" $?
setup
bash "$scripts/start-agent.sh" p1 t-a --agent codex -- -c approval_policy=never > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind codex --pane p1 -- -c approval_policy=never" ]; check "codex: -c approval_policy wins" $?

# 9. --agent sub reads sub_agent from the machine-local config.
setup
set_sub agy
bash "$scripts/start-agent.sh" p1 t-a --agent sub > /dev/null 2>&1
check "sub: exit 0" $?
started | grep -q -- "--kind agy --pane p1 -- --mode auto --settings "; check "sub: agy from config" $?

# 10. Without a config, --agent sub exits 2 and starts nothing.
setup
err=$(bash "$scripts/start-agent.sh" p1 t-a --agent sub 2>&1 > /dev/null)
[ $? -eq 2 ]; check "sub unset: exit 2" $?
grep -q 'sub_agent' <<< "$err"; check "sub unset: says what to set" $?
[ -z "$(started)" ]; check "sub unset: nothing started" $?

# 11. A bad sub_agent value or --agent value is an argument error.
setup
set_sub gemini
bash "$scripts/start-agent.sh" p1 t-a --agent sub > /dev/null 2>&1
[ $? -eq 2 ]; check "sub bad value: exit 2" $?
bash "$scripts/start-agent.sh" p1 t-a --agent foo > /dev/null 2>&1
[ $? -eq 2 ]; check "bad --agent: exit 2" $?
bash "$scripts/start-agent.sh" p1 t-a --agent agy --agent codex > /dev/null 2>&1
[ $? -eq 2 ]; check "--agent twice: exit 2" $?

# 12. The trust dialog fails fast for claude only.
setup
echo "Do you trust this folder?" > "$FAKE_PANE_TEXT"
bash "$scripts/start-agent.sh" p1 t-a > /dev/null 2>&1
[ $? -eq 1 ]; check "claude: trust dialog -> exit 1" $?
setup
echo "Do you trust this folder?" > "$FAKE_PANE_TEXT"
bash "$scripts/start-agent.sh" p1 t-a --agent agy > /dev/null 2>&1
check "agy: claude trust text ignored" $?

# 12b. agy's own trust dialog also fails fast (answering it is the human's call too).
setup
printf 'Do you trust the contents of this project?\n> Yes, I trust this folder\n' > "$FAKE_PANE_TEXT"
err=$(bash "$scripts/start-agent.sh" p1 t-a --agent agy 2>&1 > /dev/null)
[ $? -eq 1 ]; check "agy: trust dialog -> exit 1" $?
grep -q 'agy is asking to trust' <<< "$err"; check "agy: trust dialog message" $?
grep -q 'agy keeps trust per folder' <<< "$err" && grep -q -- '--agent agy' <<< "$err"; check "agy: trust dialog says how it gets trusted" $?
grep -q '^pane read p1 --source visible' "$FAKE_HERDR_LOG"; check "agy: trust check reads the visible screen" $?

# 12c. An agent whose last turn ended reports done, not idle; that is also ready for input.
setup
export FAKE_WAIT_STATE=done
bash "$scripts/start-agent.sh" p1 t-a --agent agy --continue > /dev/null 2>&1
check "done counts as ready" $?
unset FAKE_WAIT_STATE

# 12d. After agy starts, a trusted-folder entry agy dropped while rewriting its settings is reported.
agy_settings() { printf '%s' "$HOME/.gemini/antigravity-cli/settings.json"; }
setup
mkdir -p "$(dirname "$(agy_settings)")"
echo '{"trustedWorkspaces":["/w/repo"]}' > "$(agy_settings)"
err=$(bash "$scripts/start-agent.sh" p1 t-a --agent agy 2>&1 > /dev/null)
check "agy trust kept: exit 0" $?
! grep -q 'WARN' <<< "$err"; check "agy trust kept: no WARN" $?
setup
mkdir -p "$(dirname "$(agy_settings)")"
echo '{"trustedWorkspaces":[]}' > "$(agy_settings)"
err=$(bash "$scripts/start-agent.sh" p1 t-a --agent agy 2>&1 > /dev/null)
check "agy trust gone: still exit 0" $?
grep -q 'WARN.*/w/repo' <<< "$err"; check "agy trust gone: WARN names the folder" $?
setup
err=$(bash "$scripts/start-agent.sh" p1 t-a --agent agy 2>&1 > /dev/null)
! grep -q 'WARN' <<< "$err"; check "agy without a settings file: no WARN" $?

# 13. start-claude-agent.sh keeps its interface and starts claude.
setup
bash "$scripts/start-claude-agent.sh" p1 t-a --continue -- --model sonnet > /dev/null 2>&1
check "start-claude-agent: exit 0" $?
[ "$(started)" = "agent start t-a --kind claude --pane p1 -- --continue --model sonnet" ]; check "start-claude-agent: same command" $?
setup
bash "$scripts/start-claude-agent.sh" p1 t-a --agent agy > /dev/null 2>&1
[ $? -eq 2 ]; check "start-claude-agent: --agent rejected" $?
[ -z "$(started)" ]; check "start-claude-agent: nothing started" $?

# 3. No --agent: the agent recorded for the pane's worktree, else what agent-usage.py pick says.
pick_setup() { # <config lines...>: a codex machine with no usage logs (share 0%)
  setup
  mkdir -p "$XDG_CONFIG_HOME/herdr-task"
  printf '%s\n' "$@" > "$XDG_CONFIG_HOME/herdr-task/config"
  export CLAUDE_PROJECTS_DIR="$tmp/none-claude" CODEX_SESSIONS_DIR="$tmp/none-codex"
}
pick_setup sub_agent=codex
bash "$scripts/start-agent.sh" p1 t-a > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind codex --pane p1 -- --sandbox workspace-write -c sandbox_workspace_write.network_access=true --ask-for-approval on-request" ]
check "auto: pick says codex -> codex" $?

pick_setup sub_agent=codex sub_share_target=0
bash "$scripts/start-agent.sh" p1 t-a > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind claude --pane p1" ]; check "auto: share at target -> claude" $?

pick_setup sub_agent=agy
bash "$scripts/start-agent.sh" p1 t-a > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind claude --pane p1" ]; check "auto: agy is never picked by default" $?

pick_setup sub_agent=codex
bash "$scripts/start-agent.sh" p1 t-a --agent claude > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind claude --pane p1" ]; check "explicit --agent claude beats pick" $?

# Recorded in TASK.md for the worktree the pane is in (the dir name is the label made safe).
pick_setup sub_agent=codex sub_share_target=0
mkdir -p "$tmp/tasks/tk"
printf '%s\n' '- `codex-tab`: /r/a (branch: `tk`, base: `main`, agent: codex)' '- `plain#1`: /r/b (branch: `tk-2`, base: `main`)' > "$tmp/tasks/tk/TASK.md"
FAKE_PANE_CWD="$tmp/tasks/tk/codex-tab" bash "$scripts/start-agent.sh" p1 t-a > /dev/null 2>&1
[ "$(started | cut -d' ' -f1-5)" = "agent start t-a --kind codex" ]; check "recorded codex beats pick (also on restart)" $?
: > "$FAKE_HERDR_LOG"
FAKE_PANE_CWD="$tmp/tasks/tk/plain-1" bash "$scripts/start-agent.sh" p1 t-a > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind claude --pane p1" ]; check "recorded line without agent -> claude" $?
: > "$FAKE_HERDR_LOG"
FAKE_PANE_CWD="$tmp/tasks/tk" bash "$scripts/start-agent.sh" p1 t-a > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind claude --pane p1" ]; check "the task dir (coordinator) -> claude" $?
pick_setup sub_agent=codex
FAKE_PANE_CWD="/w/unknown" bash "$scripts/start-agent.sh" p1 t-a --continue > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind claude --pane p1 -- --continue" ]; check "--continue on an unrecorded pane -> claude, no pick" $?
# An adopted directory outside the tasks root is found by its path; status text does not count.
mkdir -p "$tmp/tasks/tk"
printf '%s\n' '- `ad`: /elsewhere/ad (adopted, branch: `x`, agent: codex)' '- `st`: /r/s (branch: `tk-3`, base: `main`) waiting (agent: codex)' > "$tmp/tasks/tk/TASK.md"
: > "$FAKE_HERDR_LOG"
FAKE_PANE_CWD="/elsewhere/ad" bash "$scripts/start-agent.sh" p1 t-a > /dev/null 2>&1
[ "$(started | cut -d' ' -f1-5)" = "agent start t-a --kind codex" ]; check "adopted dir: recorded codex" $?
: > "$FAKE_HERDR_LOG"
FAKE_PANE_CWD="$tmp/tasks/tk/st" bash "$scripts/start-agent.sh" p1 t-a > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind claude --pane p1" ]; check "agent: in the status text is not a record" $?
unset CLAUDE_PROJECTS_DIR CODEX_SESSIONS_DIR


# 14. start-claude-agent.sh: the coordinator stays claude; a repo tab goes through the pick.
setup
set_sub codex
bash "$scripts/start-claude-agent.sh" p1 t-task -- --model sonnet > /dev/null 2>&1
[ "$(started)" = "agent start t-task --kind claude --pane p1 -- --model sonnet" ]; check "start-claude-agent: coordinator stays claude" $?
setup
set_sub codex
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/t/repo-x" bash "$scripts/start-claude-agent.sh" p1 t-repo-x -- --model sonnet > "$tmp/out" 2>&1
started | grep -q -- "--kind codex" && ! started | grep -q -- "--model"; check "start-claude-agent: repo tab picks codex, drops --model" $?
grep -q "no prod writes" "$tmp/out"; check "start-claude-agent: codex tab prints the exception reminder" $?
setup
set_sub codex
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/t/repo-x" bash "$scripts/start-claude-agent.sh" p1 t-repo-x --continue > /dev/null 2>&1
started | grep -q -- "--kind claude"; check "start-claude-agent: --continue of an unrecorded pane stays claude" $?
setup
bash "$scripts/start-claude-agent.sh" p1 t-repo-x -- --model sonnet > /dev/null 2>&1
started | grep -q -- "--kind claude .*--model sonnet"; check "start-claude-agent: no sub agent keeps claude and its args" $?

# 15. send-instruction.sh does not send into an organization dialog.
setup
echo "This session belongs to another organization" > "$FAKE_PANE_TEXT"
bash "$scripts/send-instruction.sh" p1 "hi" > /dev/null 2>&1
[ $? -eq 5 ]; check "send-instruction: org dialog exits 5" $?
! grep -q '^agent prompt' "$FAKE_HERDR_LOG"; check "send-instruction: nothing sent into the dialog" $?
setup
bash "$scripts/send-instruction.sh" p1 "hi" > /dev/null 2>&1
check "send-instruction: no dialog sends" $?
grep -q '^agent prompt' "$FAKE_HERDR_LOG"; check "send-instruction: prompt was sent" $?
setup
echo '+ echo "This session belongs to another organization" in a diff on screen' > "$FAKE_PANE_TEXT"
bash "$scripts/send-instruction.sh" p1 "hi" > /dev/null 2>&1
check "send-instruction: the phrase mid-line (a diff) is not the dialog" $?


# 16. codex in a linked worktree gets the main repo's git dir and the Go caches; its own --add-dir wins.
setup
git init -q "$tmp/main" && git -C "$tmp/main" -c user.email=t@t -c user.name=t commit -q --allow-empty -m i \
  && git -C "$tmp/main" worktree add -q "$tmp/wt" -b wtb
mkdir -p "$HOME/go/pkg" "$HOME/Library/Caches/go-build"
export FAKE_PANE_CWD="$tmp/wt"
bash "$scripts/start-agent.sh" p1 t-a --agent codex > /dev/null 2>&1
[[ "$(started)" == *"--add-dir $tmp/main/.git --add-dir $HOME/go/pkg --add-dir $HOME/Library/Caches/go-build"* ]]
check "codex: linked worktree gets --add-dir for the git dir and Go caches" $?
bash "$scripts/start-agent.sh" p1 t-b --agent codex -- --add-dir /x > /dev/null 2>&1
[[ "$(grep 't-b' "$FAKE_HERDR_LOG" | grep 'agent start')" != *"go-build"* ]]
check "codex: an explicit --add-dir is left alone" $?
bash "$scripts/start-agent.sh" p1 t-c --agent claude > /dev/null 2>&1
[[ "$(grep 'agent start t-c' "$FAKE_HERDR_LOG")" != *"--add-dir"* ]]
check "claude: no --add-dir" $?
unset FAKE_PANE_CWD

# 16. The coordinator follows <task>/.coordinator-agent: codex gets the tasks root writable, Claude args dropped.
setup
mkdir -p "$HERDR_TASKS_ROOT/tk"
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/tk" bash "$scripts/start-claude-agent.sh" p1 tk-task --continue -- --model sonnet > /dev/null 2>&1
[ "$(started)" = "agent start tk-task --kind claude --pane p1 -- --continue --model sonnet" ]; check "coordinator: no record -> claude" $?
setup
mkdir -p "$HERDR_TASKS_ROOT/tk"; echo codex > "$HERDR_TASKS_ROOT/tk/.coordinator-agent"; set_sub codex
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/tk" bash "$scripts/start-claude-agent.sh" p1 tk-task --continue -- --model sonnet > /dev/null 2>&1
[ "$(started)" = "agent start tk-task --kind codex --pane p1 -- resume --last --sandbox workspace-write -c sandbox_workspace_write.network_access=true --ask-for-approval on-request --cd $HERDR_TASKS_ROOT/tk --disable shell_snapshot --add-dir $HERDR_TASKS_ROOT" ]
check "coordinator: record codex -> codex, --continue kept, claude args dropped, tasks root writable" $?

setup
mkdir -p "$HERDR_TASKS_ROOT/tk"; echo codex > "$HERDR_TASKS_ROOT/tk/.coordinator-agent"; set_sub codex
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/other" bash "$scripts/start-claude-agent.sh" p1 tk-task >/dev/null 2>&1
[ $? -ne 0 ] && [ -z "$(started)" ]; check "refuse a coordinator in another task's pane" $?

# 17. coordinator_agent= in the config makes codex the default coordinator; a record wins either way.
setup
mkdir -p "$HERDR_TASKS_ROOT/tk" "$XDG_CONFIG_HOME/herdr-task"
printf 'sub_agent=codex\ncoordinator_agent=codex\n' > "$XDG_CONFIG_HOME/herdr-task/config"
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/tk" bash "$scripts/start-claude-agent.sh" p1 tk-task > /dev/null 2>&1
[[ "$(started)" == *"--kind codex"* ]]; check "coordinator default codex from the config" $?
echo claude > "$HERDR_TASKS_ROOT/tk/.coordinator-agent"
: > "$FAKE_HERDR_LOG"
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/tk" bash "$scripts/start-claude-agent.sh" p1 tk-task > /dev/null 2>&1
[[ "$(started)" == *"--kind claude"* ]]; check "coordinator: a claude record beats the codex default" $?
rm "$HERDR_TASKS_ROOT/tk/.coordinator-agent"
printf 'coordinator_agent=codex\n' > "$XDG_CONFIG_HOME/herdr-task/config"   # no sub_agent: codex is not usable here
: > "$FAKE_HERDR_LOG"
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/tk" bash "$scripts/start-claude-agent.sh" p1 tk-task > /dev/null 2>&1
[[ "$(started)" == *"--kind claude"* ]]; check "coordinator: codex default needs sub_agent=codex" $?

# 18. A codex record is not honoured on a machine without sub_agent=codex.
setup
mkdir -p "$HERDR_TASKS_ROOT/tk"; echo codex > "$HERDR_TASKS_ROOT/tk/.coordinator-agent"
FAKE_PANE_CWD="$HERDR_TASKS_ROOT/tk" bash "$scripts/start-claude-agent.sh" p1 tk-task > /dev/null 2>&1
[[ "$(started)" == *"--kind claude"* ]]; check "coordinator: codex record without sub_agent=codex -> claude" $?

pick_setup sub_agent=codex primary_agent=codex sub_share_target=0
dir="$HERDR_TASKS_ROOT/tk"
mkdir -p "$dir/repo"
restore_tab() {
  : > "$FAKE_HERDR_LOG"
  FAKE_PANE_CWD="$1" bash "$scripts/$2.sh" p1 "$3" --continue > /dev/null 2>&1
}
for entry in start-agent start-claude-agent; do
  printf '%s\n' '- `repo`: path (branch: x, base: y)' > "$dir/TASK.md"
  for cwd in "$dir/repo" "$tmp/unknown"; do
    restore_tab "$cwd" "$entry" tk-repo
    [[ "$(started)" == *"--kind codex"* && "$(started)" != *resume* ]]
    check "$entry: fresh codex for $cwd" $?
  done
  restore_tab "$dir" "$entry" tk-task
  [[ "$(started)" == *"--kind codex"* && "$(started)" != *resume* ]]
  check "$entry: fresh legacy coordinator" $?
  for kind in agy claude codex; do
    printf '%s\n' "- \`repo\`: path (branch: x, base: y, agent: $kind)" > "$dir/TASK.md"
    restore_tab "$dir/repo" "$entry" tk-repo
    [[ "$(started)" == *"--kind $kind"* ]] && { [ "$kind" != codex ] || [[ "$(started)" == *"resume --last"* ]]; }
    check "$entry: recorded $kind" $?
  done
  echo '- `repo`: path (branch: x, base: y ) (agent: agy)' > "$dir/TASK.md"
  restore_tab "$dir/repo" "$entry" tk-repo
  [[ "$(started)" == *"--kind agy"* ]]
  check "$entry: separate agy annotation" $?
done
echo '- `repo`: path (branch: x, base: y) waiting (agent: agy)' > "$dir/TASK.md"
restore_tab "$dir/repo" start-agent tk-repo
[[ "$(started)" == *"--kind codex"* && "$(started)" != *resume* ]]
check "primary ignores annotations in status text" $?
echo codex > "$dir/.coordinator-agent"
restore_tab "$dir" start-claude-agent tk-task
[[ "$(started)" == *"resume --last"* && "$(started)" == *"--add-dir $HERDR_TASKS_ROOT"* ]]
check "primary resumes recorded coordinator" $?
export AGENT_USAGE_NOW=invalid
echo '- `repo`: path (branch: x, base: y)' > "$dir/TASK.md"
for cwd in "$dir/repo" "$tmp/unknown"; do
  ! restore_tab "$cwd" start-agent tk-repo && [ -z "$(started)" ]
  check "picker failure blocks $cwd" $?
done
! restore_tab "$dir" start-claude-agent tk-task && [ -z "$(started)" ]
check "picker failure blocks coordinator" $?
echo claude > "$dir/.coordinator-agent"
restore_tab "$dir" start-claude-agent tk-task && [[ "$(started)" == *"--kind claude"* ]]
check "explicit coordinator bypasses picker" $?

exit "$fails"
