#!/usr/bin/env bash
# Tests for task-adopt.sh's --agent with a fake `herdr` on PATH.
# Run: bash tests/task-adopt.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/task-adopt.sh"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() {
  # pwd -P: task-adopt.sh realpaths the path, and macOS $TMPDIR is under /var -> /private/var.
  tmp=$(cd "$(mktemp -d)" && pwd -P)
  tmps+=("$tmp")
  export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config" HERDR_TASKS_ROOT="$tmp/tasks"
  mkdir -p "$tmp/bin" "$HOME/.gemini/antigravity-cli" "$HERDR_TASKS_ROOT/t1" "$tmp/work"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
case "$1 $2" in
  "workspace list") echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"t1"}]}}' ;;
  "tab list") echo '{"result":{"tabs":[{"tab_id":"tab-task","label":"task"}]}}' ;;
  "tab create") echo '{"result":{"tab":{"tab_id":"t2"},"root_pane":{"pane_id":"p2"}}}' ;;
  *) echo '{}' ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$PATH"
  jq -n --arg p "$tmp/work" '{projects: {($p): {hasTrustDialogAccepted: true}}}' > "$HOME/.claude.json"
  echo '{"trustedWorkspaces":[]}' > "$HOME/.gemini/antigravity-cli/settings.json"
  printf '# t1\n\n## Repos\n\n## Done\n' > "$HERDR_TASKS_ROOT/t1/TASK.md"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

trusted() {
  jq -c '.trustedWorkspaces' "$HOME/.gemini/antigravity-cli/settings.json"
}

if ! command -v htask > /dev/null; then
  echo "FAIL htask is not installed; install it (mise up github:kitagry/htask) to run these tests"
  exit 1
fi

# 1. --agent agy trusts the adopted path for agy and records the agent; the label still works.
setup
bash "$script" t1 "$tmp/work" mylabel --agent agy > /dev/null 2>&1
check "agy: exit 0" $?
[ "$(trusted)" = "[\"$tmp/work\"]" ]; check "agy: path trusted for agy" $?
grep -q '^- `mylabel`: .*(adopted, branch: `-`, agent: agy)$' "$HERDR_TASKS_ROOT/t1/TASK.md"; check "agy: TASK.md line has the agent" $?

# 2. --agent before the label works too.
setup
bash "$script" t1 "$tmp/work" --agent agy mylabel > /dev/null 2>&1
grep -q '^- `mylabel`:' "$HERDR_TASKS_ROOT/t1/TASK.md"; check "option order: label kept" $?

# 3. Without --agent, agy's settings and the line are as before.
setup
bash "$script" t1 "$tmp/work" > /dev/null 2>&1
[ "$(trusted)" = "[]" ]; check "no agent: agy settings untouched" $?
grep -q '(adopted, branch: `-`)$' "$HERDR_TASKS_ROOT/t1/TASK.md"; check "no agent: line unchanged" $?

# 3b. A dir in the tasks root trusted by Claude only through the tasks root is not trusted for agy.
setup
mkdir -p "$HERDR_TASKS_ROOT/scratch/notes"
jq -n --arg p "$HERDR_TASKS_ROOT" '{projects: {($p): {hasTrustDialogAccepted: true}}}' > "$HOME/.claude.json"
err=$(bash "$script" t1 "$HERDR_TASKS_ROOT/scratch/notes" --agent agy 2>&1 > /dev/null)
check "tasks-root trust only: exit 0" $?
[ "$(trusted)" = "[]" ]; check "tasks-root trust only: not added for agy" $?
grep -q 'answer .* in the pane' <<< "$err"; check "tasks-root trust only: says to answer in the pane" $?

# 4. A bad --agent is an argument error.
setup
bash "$script" t1 "$tmp/work" --agent foo > /dev/null 2>&1
[ $? -eq 2 ]; check "bad agent: exit 2" $?

setup
export XDG_CONFIG_HOME="$HOME/.config"
mkdir -p "$XDG_CONFIG_HOME/herdr-task"
printf 'primary_agent=codex\nsub_agent=codex\n' > "$XDG_CONFIG_HOME/herdr-task/config"
bash "$script" t1 "$tmp/work" --agent claude >/dev/null 2>&1
grep -q ', agent: claude)$' "$HERDR_TASKS_ROOT/t1/TASK.md"
check "primary: preserve adopted claude" $?

exit "$fails"
