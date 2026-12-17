#!/usr/bin/env bash
# Tests for setup_agent_links.sh. HOME points at a temporary directory, so the real ~/.codex and
# ~/.gemini are never touched.
# usage: tests/setup-agent-links_test.sh
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/setup-agent-links-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
T=$(cd "$T" && pwd -P) || exit 1
pass=0 fail=0

ok() {
  echo "ok: $1"
  pass=$((pass + 1))
}
ng() {
  echo "FAIL: $1"
  fail=$((fail + 1))
}
check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then ok "$1"; else ng "$1"; fi
}

rules="$REPO/.config/agents/AGENTS.md"
skill="$REPO/.claude/skills/herdr-task"
browser_skill="$REPO/.claude/skills/browser-ops"
# Every link the script makes, as "<path under HOME> <target>".
links=(
  ".codex/AGENTS.md $rules"
  ".gemini/config/AGENTS.md $rules"
  ".codex/skills/herdr-task $skill"
  ".codex/skills/browser-ops $browser_skill"
)

run() { # <home>; sets $code and $err
  err=$(HOME="$1" bash "$REPO/setup_agent_links.sh" 2>&1 > /dev/null)
  code=$?
}

all_linked() { # <home>
  local l
  for l in "${links[@]}"; do
    # Split at the first space only: the target is under REPO, which may contain spaces.
    [ "$(readlink "$1/${l%% *}")" = "${l#* }" ] || return 1
  done
}

# 1. A fresh HOME: every link is made, parent dirs included.
h="$T/fresh"
mkdir -p "$h"
run "$h"
check "fresh: exit 0" "$code"
all_linked "$h"; check "fresh: all links point into the repo" $?
[ -f "$h/.codex/skills/herdr-task/SKILL.md" ]; check "fresh: skill reachable through the link" $?
# agy skips a symlinked skill dir and reads ~/.claude/skills itself, so it gets no skill link.
[ ! -e "$h/.gemini/config/skills/herdr-task" ] && [ ! -L "$h/.gemini/config/skills/herdr-task" ]
check "fresh: no agy skill link" $?

# The herdr-task rules are generated with $HOME filled in.
[ -f "$h/.codex/rules/herdr-task.rules" ] && grep -q "$h/.claude/skills/herdr-task/scripts/note.sh" "$h/.codex/rules/herdr-task.rules" \
  && ! grep -q '@HOME@' "$h/.codex/rules/herdr-task.rules"
check "fresh: herdr-task.rules generated with HOME replaced" $?

# 2. Running again changes nothing and still succeeds.
run "$h"
check "rerun: exit 0" "$code"
all_linked "$h"; check "rerun: links kept" $?

# 3. Something else at a link path: left alone with a WARN, the other links are made, exit 1.
h="$T/taken"
mkdir -p "$h/.codex" "$h/.gemini/config"
echo "my own rules" > "$h/.codex/AGENTS.md"
mkdir -p "$T/elsewhere"
ln -s "$T/elsewhere" "$h/.gemini/config/AGENTS.md"
run "$h"
[ "$code" -eq 1 ]; check "taken: exit 1" $?
[ "$(cat "$h/.codex/AGENTS.md")" = "my own rules" ] && [ ! -L "$h/.codex/AGENTS.md" ]; check "taken: file kept" $?
[ "$(readlink "$h/.gemini/config/AGENTS.md")" = "$T/elsewhere" ]; check "taken: other live symlink kept" $?
grep -q "WARN.*$h/.codex/AGENTS.md" <<< "$err"; check "taken: WARN names the file" $?
grep -q "WARN.*$h/.gemini/config/AGENTS.md" <<< "$err"; check "taken: WARN names the symlink" $?
[ "$(readlink "$h/.codex/skills/herdr-task")" = "$skill" ]
check "taken: the free link is still made" $?

# 4. A dangling symlink (e.g. into a removed worktree) is replaced, not reported.
h="$T/dangling"
mkdir -p "$h/.codex"
ln -s "$T/gone/.config/agents/AGENTS.md" "$h/.codex/AGENTS.md"
run "$h"
check "dangling: exit 0" "$code"
all_linked "$h"; check "dangling: replaced with a link into the repo" $?

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
