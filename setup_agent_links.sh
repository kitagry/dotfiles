#!/usr/bin/env bash
# Gives codex and agy (antigravity-cli) the same rules as Claude Code, and codex the herdr-task
# skill. .config/agents/AGENTS.md holds the rules every agent follows (CLAUDE.shared.md imports
# it for Claude), so these are symlinks to it rather than copies:
#   ~/.codex/AGENTS.md, ~/.gemini/config/AGENTS.md -> .config/agents/AGENTS.md
#   ~/.codex/skills/herdr-task                     -> .claude/skills/herdr-task
#   ~/.codex/skills/browser-ops                    -> .claude/skills/browser-ops
#   ~/.codex/rules/herdr-task.rules                <- .codex/rules/herdr-task.rules.in (generated)
# agy gets no skill link: it does not list a skill whose directory is a symlink, and it reads
# ~/.claude/skills/herdr-task/SKILL.md directly when the rules point it there.
#
# A path that already holds something else (the user's own file, a live symlink elsewhere) is
# left alone with a WARN, the other links are still made, and the script exits 1 at the end.
# A dangling symlink is replaced.
set -u

DOT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rules="$DOT_DIRECTORY/.config/agents/AGENTS.md"
skill="$DOT_DIRECTORY/.claude/skills/herdr-task"
browser_skill="$DOT_DIRECTORY/.claude/skills/browser-ops"
failed=0

link() { # <target> <link path>
  local target="$1" path="$2"
  if [[ -L "$path" && "$(readlink "$path")" == "$target" ]]; then
    return 0
  fi
  # A dangling link (made from a since-removed worktree or an old checkout) holds nothing to keep.
  if [[ -L "$path" && ! -e "$path" ]]; then
    ln -snfv "$target" "$path" || failed=1
    return 0
  fi
  if [[ -e "$path" || -L "$path" ]]; then
    echo "WARN: $path already exists and is not a link to $target; left as is." >&2
    echo "  Merge it into $target if needed, remove it, and run install.sh again." >&2
    failed=1
    return 0
  fi
  mkdir -p "$(dirname "$path")" && ln -sv "$target" "$path" || failed=1
}

link "$rules" "$HOME/.codex/AGENTS.md"
link "$rules" "$HOME/.gemini/config/AGENTS.md"
link "$skill" "$HOME/.codex/skills/herdr-task"
link "$browser_skill" "$HOME/.codex/skills/browser-ops"

# Approval-free rules for the herdr-task scripts and read-only git / gh / herdr. Generated, not
# linked, because the rules name full paths under $HOME. A failed write is a failed link.
rules_src="$DOT_DIRECTORY/.codex/rules/herdr-task.rules.in"
rules_dst="$HOME/.codex/rules/herdr-task.rules"
if [[ -f "$rules_src" ]]; then
  if mkdir -p "$(dirname "$rules_dst")" \
    && sed "s|@HOME@|$HOME|g" "$rules_src" > "$rules_dst.tmp" \
    && mv "$rules_dst.tmp" "$rules_dst"; then
    echo "generated: $rules_dst"
  else
    echo "WARN: could not generate $rules_dst" >&2
    failed=1
  fi
fi

exit "$failed"
