#!/usr/bin/env bash
# Tests for task-close.sh's cleanup of agy's trusted folders, with a fake `herdr` on PATH.
# Run: bash tests/task-close.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/task-close.sh"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() {
  tmp=$(mktemp -d)
  tmps+=("$tmp")
  export HOME="$tmp/home" HERDR_TASKS_ROOT="$tmp/tasks"
  mkdir -p "$tmp/bin" "$HOME/.gemini/antigravity-cli" "$HERDR_TASKS_ROOT/t1"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
case "$1 $2" in
  "workspace list") echo '{"result":{"workspaces":[]}}' ;;
  *) ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$PATH"

  git init -q "$tmp/repo"
  git -C "$tmp/repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q --allow-empty -m init
  git -C "$tmp/repo" worktree add -q -b a "$HERDR_TASKS_ROOT/t1/agy"
  git -C "$tmp/repo" worktree add -q -b c "$HERDR_TASKS_ROOT/t1/claude"
  printf '# t1\ncreated: 2026-12-01\n\n## Repos\n\n## Done\n' > "$HERDR_TASKS_ROOT/t1/TASK.md"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

if ! command -v htask > /dev/null; then
  echo "FAIL htask is not installed; install it (mise up github:kitagry/htask) to run these tests"
  exit 1
fi

# 1. The removed worktrees' entries leave agy's trustedWorkspaces; other entries and settings stay.
setup
f="$HOME/.gemini/antigravity-cli/settings.json"
printf '{"model":"m","trustedWorkspaces":["/a","%s"]}\n' "$HERDR_TASKS_ROOT/t1/agy" > "$f"
bash "$script" t1 --force > /dev/null 2>&1
check "close: exit 0" $?
[ ! -e "$HERDR_TASKS_ROOT/t1/agy" ]; check "close: worktree removed" $?
[ "$(jq -c . "$f")" = '{"model":"m","trustedWorkspaces":["/a"]}' ]; check "close: agy entry removed" $?

# 2. Without agy's settings file, closing works as before.
setup
bash "$script" t1 --force > /dev/null 2>&1
check "close without agy settings: exit 0" $?
[ ! -e "$HOME/.gemini/antigravity-cli/settings.json" ]; check "close without agy settings: not created" $?

exit "$fails"
