#!/usr/bin/env bash
# Tests for the scripts that edit TASK.md through `htask taskmd` (task-add-repo,
# task-adopt, task-remove-repo, task-close), with a fake `herdr` on PATH:
# they stop before touching anything when htask is missing or too old, and
# with the real htask (>= HTASK_MIN_VERSION) they rewrite TASK.md.
# Run: bash tests/htask-wrapper.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
scripts="$here/../scripts"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

# PATH entries that hold an htask (the real one, a mise shim) are replaced so a
# test can choose between no htask, a fake one, and the real one. Such a dir may
# hold other tools too (a mise shims dir has jq, git, ...), so its other
# executables are linked into a stand-in dir rather than the dir being dropped.
real_htask=$(command -v htask || true)
# A mise shim finds its tool through $HOME, which setup replaces, so link the binary itself.
if [ -n "$real_htask" ] && [ "$(basename "$(readlink -f "$real_htask")")" = mise ]; then
  real_htask=$(mise which htask)
fi
path_without_htask=""
nohtask_root=$(mktemp -d)
tmps+=("$nohtask_root")
IFS=: read -r -a path_dirs <<< "$PATH"
i=0
for d in "${path_dirs[@]}"; do
  [ -n "$d" ] || continue
  if [ -x "$d/htask" ]; then
    i=$((i + 1))
    mkdir "$nohtask_root/$i"
    for f in "$d"/*; do
      [ "${f##*/}" != htask ] && [ -f "$f" ] && [ -x "$f" ] && ln -s "$f" "$nohtask_root/$i/${f##*/}"
    done
    d="$nohtask_root/$i"
  fi
  path_without_htask="$path_without_htask:$d"
done
path_without_htask=${path_without_htask#:}

setup() {
  # pwd -P: is_trusted (lib.sh) resolves symlinks before looking the path up in .claude.json,
  # and macOS $TMPDIR is under /var -> /private/var.
  tmp=$(cd "$(mktemp -d)" && pwd -P)
  tmps+=("$tmp")
  export HOME="$tmp/home" HERDR_TASKS_ROOT="$tmp/tasks"
  export FAKE_HERDR_LOG="$tmp/herdr.log"
  : > "$FAKE_HERDR_LOG"
  mkdir -p "$tmp/bin" "$HOME" "$HERDR_TASKS_ROOT/t1"
  jq -n --arg p "$tmp" '{projects: {($p): {hasTrustDialogAccepted: true}}}' > "$HOME/.claude.json"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_HERDR_LOG"
case "$1 $2" in
  "workspace list") echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"t1"}]}}' ;;
  "tab list") echo '{"result":{"tabs":[{"tab_id":"tab-task","label":"task"},{"tab_id":"tab-ex","label":"example#123"}]}}' ;;
  "tab create") echo '{"result":{"tab":{"tab_id":"tab-new"},"root_pane":{"pane_id":"p-new"}}}' ;;
  *) echo '{}' ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$path_without_htask"

  # -b main: HOME is replaced above, so the user's init.defaultBranch is not read,
  # and task-add-repo.sh falls back to base "main" when the repo has no origin.
  git init -q -b main "$tmp/repo"
  git -C "$tmp/repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q --allow-empty -m init
  git -C "$tmp/repo" worktree add -q -b ex "$HERDR_TASKS_ROOT/t1/example-123"
  printf '# t1\ncreated: 2026-01-01\n\n## Repos\n- `example#123`: x\n\n## Done\n' > "$HERDR_TASKS_ROOT/t1/TASK.md"
  cp "$HERDR_TASKS_ROOT/t1/TASK.md" "$tmp/TASK.md.orig"
}

use_real_htask() {
  ln -s "$real_htask" "$tmp/bin/htask"
}

fake_htask() { # <version>
  printf '#!/usr/bin/env bash\n[ "$1" = version ] && echo "htask %s" && exit 0\necho "fake htask $*" >&2\nexit 1\n' "$1" > "$tmp/bin/htask"
  chmod +x "$tmp/bin/htask"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

if [ -z "$real_htask" ]; then
  echo "FAIL htask is not installed; install it (mise up github:kitagry/htask) to run these tests"
  exit 1
fi

# Each script with its arguments. Every one would otherwise change TASK.md.
run_script() { # <name>
  case "$1" in
    task-add-repo) bash "$scripts/task-add-repo.sh" t1 "$tmp/repo" --label 'new#1' ;;
    task-adopt) mkdir -p "$tmp/adopt" && bash "$scripts/task-adopt.sh" t1 "$tmp/adopt" ;;
    task-remove-repo) bash "$scripts/task-remove-repo.sh" t1 example-123 --force ;;
    task-close) bash "$scripts/task-close.sh" t1 --force ;;
  esac
}

# 1. No htask, or one older than HTASK_MIN_VERSION: exit 1 with how to update,
#    before herdr, the worktrees, or TASK.md are touched.
for s in task-add-repo task-adopt task-remove-repo task-close; do
  for kind in missing old; do
    setup
    [ "$kind" = old ] && fake_htask 0.4.3
    err=$(run_script "$s" 2>&1 > /dev/null)
    code=$?
    [ "$code" -eq 1 ]; check "$s ($kind htask): exit 1" $?
    grep -qF 'mise up github:kitagry/htask' <<< "$err"; check "$s ($kind htask): says how to update" $?
    cmp -s "$tmp/TASK.md.orig" "$HERDR_TASKS_ROOT/t1/TASK.md"; check "$s ($kind htask): TASK.md untouched" $?
    [ -e "$HERDR_TASKS_ROOT/t1/example-123" ]; check "$s ($kind htask): worktree kept" $?
    ! grep -qE '^(tab|workspace) (create|close)' "$FAKE_HERDR_LOG"; check "$s ($kind htask): herdr not changed" $?
  done
done

# 2. task-add-repo: the worktree dir follows htask's dir name, the line goes to Repos.
setup
use_real_htask
out=$(bash "$scripts/task-add-repo.sh" t1 "$tmp/repo" --label 'new#1' 2> /dev/null)
check "add-repo: exit 0" $?
grep -qF "WT_PATH=$HERDR_TASKS_ROOT/t1/new-1" <<< "$out"; check "add-repo: worktree dir from the label" $?
[ -f "$HERDR_TASKS_ROOT/t1/new-1/.git" ]; check "add-repo: worktree created" $?
sed -n '/^## Repos/,/^## Done/p' "$HERDR_TASKS_ROOT/t1/TASK.md" | grep -q '^- `new#1`: '; check "add-repo: line in Repos" $?

# 3. task-adopt: the line goes to Repos.
setup
use_real_htask
mkdir -p "$tmp/adopt"
bash "$scripts/task-adopt.sh" t1 "$tmp/adopt" > /dev/null 2>&1
check "adopt: exit 0" $?
sed -n '/^## Repos/,/^## Done/p' "$HERDR_TASKS_ROOT/t1/TASK.md" | grep -q "^- \`adopt\`: $tmp/adopt (adopted"; check "adopt: line in Repos" $?

# 4. task-close: TASK.md is archived with "closed:" under "created:".
setup
use_real_htask
bash "$scripts/task-close.sh" t1 --force > /dev/null 2>&1
check "close: exit 0" $?
archived=$(find "$HERDR_TASKS_ROOT/_archive" -name TASK.md)
[ -n "$archived" ] && [ "$(sed -n 3p "$archived")" = "closed: $(date +%F)" ]; check "close: closed: under created:" $?
[ "$(ls -l "$archived" | cut -c1-10)" = "$(ls -l "$tmp/TASK.md.orig" | cut -c1-10)" ]; check "close: archived TASK.md keeps its mode" $?
[ ! -e "$HERDR_TASKS_ROOT/t1" ]; check "close: task dir removed" $?
[ -z "$(find "$HERDR_TASKS_ROOT" -maxdepth 1 -name '.*' ! -name . ! -name .inbox)" ]; check "close: no temp file left" $?

# 5. task-close when `htask taskmd close` fails: nothing is closed, removed, or archived,
#    since a half-archived task can only be fixed by hand.
setup
fake_htask 0.5.0
bash "$scripts/task-close.sh" t1 --force > /dev/null 2>&1
[ $? -eq 1 ]; check "close fails: exit 1" $?
! grep -q '^workspace close' "$FAKE_HERDR_LOG"; check "close fails: workspace kept" $?
[ -e "$HERDR_TASKS_ROOT/t1/example-123/.git" ]; check "close fails: worktree kept" $?
cmp -s "$tmp/TASK.md.orig" "$HERDR_TASKS_ROOT/t1/TASK.md"; check "close fails: TASK.md untouched" $?
[ ! -e "$HERDR_TASKS_ROOT/_archive" ]; check "close fails: nothing archived" $?
[ -z "$(find "$HERDR_TASKS_ROOT" -maxdepth 1 -name '.*' ! -name .)" ]; check "close fails: no temp file left" $?

# 6. task-add-repo when `htask taskmd dir-name` fails: exit 1 with nothing created.
#    Every label would otherwise look taken (its dir name is empty and "$dir/"
#    exists), and the search for a free one would never end. The watchdog turns
#    that hang into a failure; macOS has no `timeout`.
setup
fake_htask 0.5.0
bash "$scripts/task-add-repo.sh" t1 "$tmp/repo" > /dev/null 2>&1 &
pid=$!
(sleep 20 && kill "$pid") > /dev/null 2>&1 &
watchdog=$!
wait "$pid"
code=$?
kill "$watchdog" 2> /dev/null
[ "$code" -eq 1 ]; check "add-repo dir-name fails: exit 1" $?
! grep -q '^tab create' "$FAKE_HERDR_LOG"; check "add-repo dir-name fails: no tab" $?
cmp -s "$tmp/TASK.md.orig" "$HERDR_TASKS_ROOT/t1/TASK.md"; check "add-repo dir-name fails: TASK.md untouched" $?

exit "$fails"
