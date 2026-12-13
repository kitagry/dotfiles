#!/usr/bin/env bash
# Tests for .config/fish/conf.d/herdr-task.fish: in a herdr pane whose
# HERDR_TASK was lost (herdr restored the session), it exports HERDR_TASK /
# HERDR_TASK_DIR again from the workspace label. `herdr` is a stub and
# HERDR_TASKS_ROOT a scratch dir. Needs fish; skipped (exit 0) where it is not installed.
# usage: tests/herdr-task-env_test.sh
set -uo pipefail

FISH=$(command -v fish) || {
  echo "skip: fish is not installed"
  exit 0
}

REPO="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/herdr-task-env-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
pass=0 fail=0

# HOME holds the skill where the conf.d snippet looks for it, as install.sh links it.
mkdir -p "$T/bin" "$T/home/.claude/skills" "$T/empty-home" "$T/tasks/t1"
ln -s "$REPO/.claude/skills/herdr-task" "$T/home/.claude/skills/herdr-task"
cat >"$T/bin/herdr" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"$T/herdr.log"
case "\$1 \$2" in
  "workspace list") echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"t1"},{"workspace_id":"w2","label":"master"}]}}' ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$T/bin/herdr"

ok() { echo "ok   $1"; pass=$((pass + 1)); }
ng() { echo "FAIL $1"; fail=$((fail + 1)); }

# Sources the snippet in a fresh fish with only the given variables; prints
# "<HERDR_TASK>|<HERDR_TASK_DIR>" and leaves stderr in $T/stderr.
run() { # [VAR=value ...]
  : >"$T/herdr.log"
  env -i PATH="$T/bin:$PATH" HOME="$T/home" HERDR_TASKS_ROOT="$T/tasks" "$@" \
    "$FISH" --no-config -c "source '$REPO/.config/fish/conf.d/herdr-task.fish'; echo \"\$HERDR_TASK|\$HERDR_TASK_DIR\"" \
    2>"$T/stderr"
}

out=$(run HERDR_ENV=1 HERDR_WORKSPACE_ID=w1)
[ "$out" = "t1|$T/tasks/t1" ] && ok "lost in a task pane: both exported" || ng "lost in a task pane: both exported (got: $out)"
[ ! -s "$T/stderr" ] && ok "lost in a task pane: silent" || ng "lost in a task pane: silent"

out=$(run HERDR_ENV=1 HERDR_WORKSPACE_ID=w1 HERDR_TASK=other HERDR_TASK_DIR=/x/other)
[ "$out" = "other|/x/other" ] && ok "already set: kept" || ng "already set: kept (got: $out)"
[ ! -s "$T/herdr.log" ] && ok "already set: herdr not run" || ng "already set: herdr not run"

out=$(run HERDR_WORKSPACE_ID=w1)
[ "$out" = "|" ] && ok "outside herdr: nothing set" || ng "outside herdr: nothing set (got: $out)"
[ ! -s "$T/herdr.log" ] && ok "outside herdr: herdr not run" || ng "outside herdr: herdr not run"

out=$(run HERDR_ENV=1 HERDR_WORKSPACE_ID=w2)
[ "$out" = "|" ] && [ ! -s "$T/stderr" ] && ok "not a task: nothing set, silent" || ng "not a task: nothing set, silent (got: $out)"

out=$(run HERDR_ENV=1 HERDR_WORKSPACE_ID=w1 HOME="$T/empty-home")
[ "$out" = "|" ] && [ ! -s "$T/stderr" ] && ok "skill not installed: nothing set, silent" || ng "skill not installed: nothing set, silent (got: $out)"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
