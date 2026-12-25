#!/usr/bin/env bash
# Tests for scripts/codex-review.sh. `codex` is a stub, so nothing calls the real one.
set -uo pipefail

SCRIPT="$(cd "$(dirname "$0")/../scripts" && pwd)/codex-review.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/codex-review-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
pass=0 fail=0
check() { # check <name> <condition exit status>
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi
}

mkdir -p "$T/bin"
cat >"$T/bin/codex" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$@" >"$T/args"
echo "stub finding"
exit "\${STUB_EXIT:-0}"
STUB
chmod +x "$T/bin/codex"

export XDG_CONFIG_HOME="$T/cfg"
mkdir -p "$T/cfg/herdr-task"
printf 'sub_agent=codex\n' >"$T/cfg/herdr-task/config"

repo="$T/repo"
git init -q -b main "$repo"
git -C "$repo" config user.email t@example.com
git -C "$repo" config user.name t
echo a >"$repo/f" && git -C "$repo" add f && git -C "$repo" commit -qm init
git -C "$repo" update-ref refs/remotes/origin/main HEAD
git -C "$repo" checkout -qb feat

PATH="$T/bin:$PATH" bash "$SCRIPT" "$repo" >"$T/out" 2>"$T/err"
check "no diff: exit 2" $([ $? -eq 2 ] && echo 0 || echo 1)

echo b >>"$repo/f" && git -C "$repo" commit -qam change
PATH="$T/bin:$PATH" bash "$SCRIPT" "$repo" >"$T/out" 2>"$T/err"
check "diff: exit 0" $([ $? -eq 0 ] && echo 0 || echo 1)
check "diff: findings on stdout" $(grep -q 'stub finding' "$T/out" && echo 0 || echo 1)
check "diff: reviews against origin/main" $(grep -qx 'origin/main' "$T/args" && echo 0 || echo 1)

git -C "$repo" update-ref refs/remotes/origin/develop main
PATH="$T/bin:$PATH" bash "$SCRIPT" --base develop "$repo" >"$T/out" 2>"$T/err"
check "--base is passed" $(grep -qx 'origin/develop' "$T/args" && echo 0 || echo 1)

STUB_EXIT=3 PATH="$T/bin:$PATH" bash "$SCRIPT" "$repo" >"$T/out" 2>"$T/err"
check "codex failure: exit 1" $([ $? -eq 1 ] && echo 0 || echo 1)

(
  export HOME="$T" CODEX_SESSIONS_DIR="$T/sessions" CLAUDE_PROJECTS_DIR="$T/projects"
  mkdir -p "$CODEX_SESSIONS_DIR"
  echo primary_agent=codex >> "$T/cfg/herdr-task/config"
  echo '{"timestamp":"today","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":100,"resets_at":4102444800}}}}' > "$CODEX_SESSIONS_DIR/session.jsonl"
  : > "$T/args"
  PATH="$T/bin:$PATH" bash "$SCRIPT" "$repo" >"$T/out" 2>"$T/err"
  [ $? -eq 3 ] && [ ! -s "$T/args" ] && grep -q limit "$T/err"
)
check "primary: limit blocks codex review" $?
printf 'sub_agent=codex\n' >"$T/cfg/herdr-task/config"

# A hung codex is killed by the watchdog.
mv "$T/bin/codex" "$T/bin/codex.ok"
printf '#!/usr/bin/env bash\nsleep 30\n' >"$T/bin/codex" && chmod +x "$T/bin/codex"
CODEX_REVIEW_TIMEOUT_SECS=1 PATH="$T/bin:$PATH" bash "$SCRIPT" "$repo" >"$T/out" 2>"$T/err"
check "codex hang: exit 1" $([ $? -eq 1 ] && echo 0 || echo 1)
mv "$T/bin/codex.ok" "$T/bin/codex"

# A repo whose default branch is master (no origin/main) falls back to it.
git -C "$repo" update-ref refs/remotes/origin/master main
git -C "$repo" update-ref -d refs/remotes/origin/main
git -C "$repo" update-ref -d refs/remotes/origin/develop
PATH="$T/bin:$PATH" bash "$SCRIPT" "$repo" >"$T/out" 2>"$T/err"
check "master fallback" $(grep -qx 'origin/master' "$T/args" && echo 0 || echo 1)

# A base that does not exist is an error (exit 1), not a silent skip (exit 2).
PATH="$T/bin:$PATH" bash "$SCRIPT" --base nope "$repo" >"$T/out" 2>"$T/err"
check "missing base: exit 1" $([ $? -eq 1 ] && echo 0 || echo 1)

# Without codex on PATH the script says so instead of failing obscurely.
mkdir "$T/no-codex"
for tool in bash dirname sed tail; do ln -s "$(command -v "$tool")" "$T/no-codex/$tool"; done
PATH="$T/no-codex" bash "$SCRIPT" "$repo" >"$T/out" 2>"$T/err"
check "no codex: exit 2" $([ $? -eq 2 ] && echo 0 || echo 1)

# Machines without sub_agent=codex (private Macs): exit 2 and codex is never called.
echo b >>"$repo/f" && git -C "$repo" commit -qam again
for cfg in 'sub_agent=agy' ''; do
  printf '%s\n' "$cfg" >"$T/cfg/herdr-task/config"
  rm -f "$T/args"
  PATH="$T/bin:$PATH" bash "$SCRIPT" "$repo" >"$T/out" 2>"$T/err"
  check "sub_agent='${cfg#sub_agent=}': exit 2" $([ $? -eq 2 ] && echo 0 || echo 1)
  check "sub_agent='${cfg#sub_agent=}': codex not called" $([ ! -e "$T/args" ] && echo 0 || echo 1)
done
rm -f "$T/cfg/herdr-task/config"
PATH="$T/bin:$PATH" bash "$SCRIPT" "$repo" >"$T/out" 2>"$T/err"
check "no config file: exit 2" $([ $? -eq 2 ] && echo 0 || echo 1)

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
