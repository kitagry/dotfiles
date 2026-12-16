#!/usr/bin/env bash
# Gives codex and agy (antigravity-cli) the same rules as Claude Code, and codex the herdr-task
# skill. .config/agents/AGENTS.md holds the rules every agent follows (CLAUDE.shared.md imports
# it for Claude), so these are symlinks to it rather than copies:
#   ~/.codex/AGENTS.md, ~/.gemini/config/AGENTS.md -> .config/agents/AGENTS.md
#   ~/.codex/skills/herdr-task                     -> .claude/skills/herdr-task
#   ~/.codex/skills/browser-ops                    -> .claude/skills/browser-ops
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

exit "$failed"
