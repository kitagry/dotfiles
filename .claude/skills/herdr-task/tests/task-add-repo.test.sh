#!/usr/bin/env bash
# Tests for task-add-repo.sh's TASK.md line with a fake `herdr` on PATH.
# Run: bash tests/task-add-repo.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/task-add-repo.sh"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() {
  # pwd -P: is_trusted (lib.sh) resolves symlinks before looking the path up in .claude.json,
  # and macOS $TMPDIR is under /var -> /private/var.
  tmp=$(cd "$(mktemp -d)" && pwd -P)
  tmps+=("$tmp")
  export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config" HERDR_TASKS_ROOT="$tmp/tasks"
  mkdir -p "$tmp/bin" "$HOME" "$HERDR_TASKS_ROOT/t1"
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

  git init -q -b main "$tmp/repo"
  git -C "$tmp/repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q --allow-empty -m init
  jq -n --arg p "$tmp/repo" '{projects: {($p): {hasTrustDialogAccepted: true}}}' > "$HOME/.claude.json"
  printf '# t1\n\n## Repos\n\n## Done\n' > "$HERDR_TASKS_ROOT/t1/TASK.md"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

repo_line() {
  grep '^- `' "$HERDR_TASKS_ROOT/t1/TASK.md"
}

if ! command -v htask > /dev/null; then
  echo "FAIL htask is not installed; install it (mise up github:kitagry/htask) to run these tests"
  exit 1
fi

# 1. Without --agent the line is as before (claude is the default).
setup
bash "$script" t1 "$tmp/repo" --base main > /dev/null 2>&1
check "no agent: exit 0" $?
[ "$(repo_line)" = "- \`repo\`: $tmp/repo (branch: \`t1\`, base: \`main\`)" ]; check "no agent: line unchanged" $?

# 2. --agent is written to the line.
setup
bash "$script" t1 "$tmp/repo" --base main --agent agy > /dev/null 2>&1
check "agy: exit 0" $?
[ "$(repo_line)" = "- \`repo\`: $tmp/repo (branch: \`t1\`, base: \`main\`) (agent: agy)" ]; check "agy: line has (agent: agy)" $?

# 3. --agent sub is written as the agent it resolves to, so a restart picks the same one.
setup
mkdir -p "$XDG_CONFIG_HOME/herdr-task"
echo 'sub_agent=codex' > "$XDG_CONFIG_HOME/herdr-task/config"
bash "$script" t1 "$tmp/repo" --base main --agent sub > /dev/null 2>&1
repo_line | grep -q '(agent: codex)$'; check "sub: resolved to codex" $?

# 4. A bad --agent is an argument error before anything is created.
setup
bash "$script" t1 "$tmp/repo" --base main --agent sub > /dev/null 2>&1
[ $? -eq 2 ]; check "sub unset: exit 2" $?
[ ! -e "$HERDR_TASKS_ROOT/t1/repo" ]; check "sub unset: no worktree" $?

exit "$fails"
