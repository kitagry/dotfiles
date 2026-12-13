#!/usr/bin/env bash
# Installs or updates herdr's agent integrations this machine uses: claude, and
# the sub agent in ~/.config/herdr-task/config (sub_agent=codex|agy). Without an
# integration herdr cannot tell whether the agent is working or idle, so
# start-agent.sh and send-instruction.sh can't confirm anything.
#
# Usage: install-integrations.sh [--dry-run]
#   --dry-run  print what would be installed; change nothing
#
# claude is special: `herdr integration install claude` also writes a
# SessionStart hook into ~/.claude/settings.json, which is a symlink into
# dotfiles. It finds its existing entry only by the absolute path, so the
# "$HOME/..." entry dotfiles has does not count and every install adds a
# duplicate (herdr 0.9.5). So herdr installs into a scratch HOME, and only the
# hook script is copied into ~/.claude/hooks. settings.json is left to dotfiles:
# if the new version wants a hook settings.json does not have, this prints it
# and stops so it can be added to dotfiles first.
#
# codex and agy keep their settings outside dotfiles (~/.codex, ~/.gemini), so
# their integrations are installed in place.
set -euo pipefail

dry_run=0
case "${1:-}" in
  "") ;;
  --dry-run) dry_run=1 ;;
  *) echo "usage: $0 [--dry-run]" >&2; exit 2 ;;
esac

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib.sh"

sub=$(sub_agent)
if [ -n "$sub" ]; then
  sub=$(resolve_agent sub) || exit 2
fi

status=$(herdr integration status)
# "claude: outdated (v10 < v11) (/path)" -> "outdated"
integration_state() { # <integration>
  printf '%s\n' "$status" | sed -n "s/^$1: \([a-z ]*\) (.*/\1/p" | head -1
}

# "<event>\t<what follows herdr-agent-state.sh>" for each herdr hook in a settings.json,
# so the absolute-path and the "$HOME" forms of the same hook compare equal.
herdr_hooks() { # <settings.json>
  jq -r '(.hooks // {}) | to_entries[] | .key as $e | .value[]? | .hooks[]?
      | select(.command? // "" | test("herdr-agent-state\\.sh"))
      | "\($e)\t\(.command | sub(".*herdr-agent-state\\.sh[\"'"'"']?"; ""))"' "$1" | LC_ALL=C sort -u
}

scratch=""
trap '[ -z "$scratch" ] || rm -rf "$scratch"' EXIT

install_claude() {
  # herdr follows CLAUDE_CONFIG_DIR like claude does, so the real files are there when it is set.
  local claude_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}" missing
  local hook="$claude_dir/hooks/herdr-agent-state.sh" settings="$claude_dir/settings.json"
  if [ -L "$hook" ]; then
    echo "ERROR: $hook is a symlink; update the file it points to instead" >&2
    return 1
  fi
  if [ "$dry_run" -eq 1 ]; then
    echo "would update the claude hook ($hook); settings.json is not changed"
    return 0
  fi
  scratch=$(mktemp -d)
  # herdr refuses a HOME without ~/.claude.
  mkdir "$scratch/.claude"
  # Without -u, CLAUDE_CONFIG_DIR would send the install to the real settings.json.
  env -u CLAUDE_CONFIG_DIR HOME="$scratch" herdr integration install claude > /dev/null
  missing=$(LC_ALL=C comm -23 <(herdr_hooks "$scratch/.claude/settings.json") \
    <(if [ -f "$settings" ]; then herdr_hooks "$settings"; fi))
  if [ -n "$missing" ]; then
    echo "ERROR: $settings lacks hooks the new claude integration needs (event, args):" >&2
    printf '%s\n' "$missing" | sed 's/^/  /' >&2
    echo "  Add them to dotfiles' .claude/settings.json as bash \"\$HOME/.claude/hooks/herdr-agent-state.sh\" <args>; herdr would write:" >&2
    jq '.hooks' "$scratch/.claude/settings.json" >&2
    return 1
  fi
  mkdir -p "$(dirname "$hook")"
  cp "$scratch/.claude/hooks/herdr-agent-state.sh" "$hook.tmp"
  chmod +x "$hook.tmp"
  mv "$hook.tmp" "$hook"
  echo "updated the claude hook ($hook)"
}

install_in_place() { # <integration>
  if [ "$dry_run" -eq 1 ]; then
    echo "would install the $1 integration"
    return 0
  fi
  herdr integration install "$1" > /dev/null
  echo "installed the $1 integration"
}

if [ "$(integration_state claude)" = current ]; then
  echo "claude: current"
else
  install_claude
fi

case "$sub" in
  "") echo "no sub agent set in $(herdr_task_config); only claude" ;;
  agy) integration=antigravity-cli ;;
  codex) integration=codex ;;
esac
if [ -n "$sub" ]; then
  if [ "$(integration_state "$integration")" = current ]; then
    echo "$integration: current"
  else
    install_in_place "$integration"
  fi
fi
