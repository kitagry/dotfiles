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
  "agent wait") exit 0 ;;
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
[ "$(started)" = "agent start t-a --kind agy --pane p1 -- --mode auto -c --model gemini-4-neon-high" ]; check "agy: --mode auto -c" $?

# 5. An explicit --mode replaces the default one.
setup
bash "$scripts/start-agent.sh" p1 t-a --agent agy -- --mode plan > /dev/null 2>&1
[ "$(started)" = "agent start t-a --kind agy --pane p1 -- --mode plan" ]; check "agy: explicit --mode wins" $?

# 6. agy may get --settings: only the claude wrapper injects it.
setup
bash "$scripts/start-agent.sh" p1 t-a --agent agy -- --settings '{}' > /dev/null 2>&1
check "agy: --settings allowed" $?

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

# 9. --agent sub reads sub_agent from the machine-local config.
setup
set_sub agy
bash "$scripts/start-agent.sh" p1 t-a --agent sub > /dev/null 2>&1
check "sub: exit 0" $?
[ "$(started)" = "agent start t-a --kind agy --pane p1 -- --mode auto" ]; check "sub: agy from config" $?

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
grep -qF "cd $HERDR_TASKS_ROOT && agy" <<< "$err"; check "agy: trust dialog says how to trust" $?

# 13. start-claude-agent.sh keeps its interface and starts claude.
setup
bash "$scripts/start-claude-agent.sh" p1 t-a --continue -- --model sonnet > /dev/null 2>&1
check "start-claude-agent: exit 0" $?
[ "$(started)" = "agent start t-a --kind claude --pane p1 -- --continue --model sonnet" ]; check "start-claude-agent: same command" $?
setup
bash "$scripts/start-claude-agent.sh" p1 t-a --agent agy > /dev/null 2>&1
[ $? -eq 2 ]; check "start-claude-agent: --agent rejected" $?
[ -z "$(started)" ]; check "start-claude-agent: nothing started" $?

exit "$fails"
