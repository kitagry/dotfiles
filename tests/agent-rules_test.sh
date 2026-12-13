#!/usr/bin/env bash
# Checks the split between .config/agents/AGENTS.md (rules for every coding agent: Claude Code,
# codex, agy) and .claude/CLAUDE.shared.md (Claude-only rules, which imports AGENTS.md).
# usage: tests/agent-rules_test.sh
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
agents="$REPO/.config/agents/AGENTS.md"
shared="$REPO/.claude/CLAUDE.shared.md"
pass=0 fail=0

ok() {
  echo "ok: $1"
  pass=$((pass + 1))
}
ng() {
  echo "FAIL: $1"
  fail=$((fail + 1))
}

[ -f "$agents" ] || {
  echo "FAIL: $agents does not exist"
  exit 1
}

# CLAUDE.shared.md pulls AGENTS.md in through the path install.sh links it to.
if grep -qx '@~/.config/agents/AGENTS.md' "$shared"; then
  ok "CLAUDE.shared.md imports ~/.config/agents/AGENTS.md"
else
  ng "CLAUDE.shared.md imports ~/.config/agents/AGENTS.md"
fi

# codex and agy read AGENTS.md as is: Claude's @path imports would stay plain text there.
if grep -nE '^@[~/.]' "$agents"; then
  ng "AGENTS.md has no @ imports"
else
  ok "AGENTS.md has no @ imports"
fi

# agy caps a rule file at 24,000 bytes and cuts the rest.
size=$(wc -c < "$agents")
if [ "$size" -le 24000 ]; then ok "AGENTS.md is within agy's 24,000 bytes ($size)"; else ng "AGENTS.md is within agy's 24,000 bytes ($size)"; fi

# Names only Claude Code has belong in CLAUDE.shared.md: the other agents cannot act on them.
claude_only='mcp__|/code-review|SendFeedback|CLAUDE\.local\.md|tdd-workflow|/tdd:|stacked-prs. skill|settings\.json|system reminder'
if grep -nE "$claude_only" "$agents"; then
  ng "AGENTS.md names nothing Claude-only"
else
  ok "AGENTS.md names nothing Claude-only"
fi

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
