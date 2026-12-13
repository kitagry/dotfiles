#!/usr/bin/env bash
# Tests for install-integrations.sh with a fake `herdr` on PATH.
# Run: bash tests/install-integrations.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/install-integrations.sh"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

# The settings.json herdr writes into an empty HOME (an absolute path, as herdr 0.9.5 does).
herdr_settings='{"hooks":{"SessionStart":[{"matcher":"^(startup|resume|clear|compact|fork)$","hooks":[{"type":"command","command":"bash '"'"'HOMEDIR/.claude/hooks/herdr-agent-state.sh'"'"' session","timeout":10}]}]}}'
# dotfiles' settings.json registers the same hook through $HOME.
dotfiles_settings='{"hooks":{"SessionStart":[{"matcher":"*","hooks":[{"type":"command","command":"bash \"$HOME/.claude/hooks/herdr-agent-state.sh\" session","timeout":10}]}]}}'

setup() { # <claude status> <antigravity-cli status> <codex status>
  tmp=$(cd "$(mktemp -d)" && pwd -P)
  tmps+=("$tmp")
  export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config"
  export FAKE_HERDR_LOG="$tmp/herdr.log" FAKE_SETTINGS="$herdr_settings"
  : > "$FAKE_HERDR_LOG"
  mkdir -p "$tmp/bin" "$HOME/.claude/hooks" "$tmp/dotfiles"
  printf '%s\n' "$dotfiles_settings" > "$tmp/dotfiles/settings.json"
  ln -s "$tmp/dotfiles/settings.json" "$HOME/.claude/settings.json"
  printf '# HERDR_INTEGRATION_VERSION=10\nold\n' > "$HOME/.claude/hooks/herdr-agent-state.sh"
  printf 'claude: %s (x)\ncodex: %s (x)\nantigravity-cli: %s (x)\n' "$1" "$3" "$2" > "$tmp/status"
  export FAKE_STATUS="$tmp/status"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
printf 'HOME=%s %s\n' "$HOME" "$*" >> "$FAKE_HERDR_LOG"
case "$1 $2 ${3:-}" in
  "integration status ") cat "$FAKE_STATUS" ;;
  "integration install claude")
    # Like herdr 0.9.5: it follows CLAUDE_CONFIG_DIR and refuses a missing claude directory.
    d="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
    [ -d "$d" ] || { echo "claude directory not found at $d. install claude code first"; exit 1; }
    mkdir -p "$d/hooks"
    printf '# HERDR_INTEGRATION_VERSION=11\nnew\n' > "$d/hooks/herdr-agent-state.sh"
    printf '%s\n' "${FAKE_SETTINGS//HOMEDIR\/.claude/$d}" > "$d/settings.json"
    ;;
  "integration install "*) ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$PATH"
}

set_sub() { # <value>
  mkdir -p "$XDG_CONFIG_HOME/herdr-task"
  printf 'sub_agent=%s\n' "$1" > "$XDG_CONFIG_HOME/herdr-task/config"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

installs() { # the install calls, without the HOME prefix
  sed -n 's/^HOME=[^ ]* \(integration install .*\)/\1/p' "$FAKE_HERDR_LOG"
}

# 1. An outdated claude integration: the hook is updated, settings.json (dotfiles) is not touched,
#    and herdr's install ran in a scratch HOME.
setup "outdated (v10 < v11)" "current (v4)" "not installed"
before=$(cat "$tmp/dotfiles/settings.json")
bash "$script" > /dev/null 2>&1
check "claude outdated: exit 0" $?
grep -q 'VERSION=11' "$HOME/.claude/hooks/herdr-agent-state.sh"; check "claude outdated: hook updated" $?
[ "$(cat "$tmp/dotfiles/settings.json")" = "$before" ]; check "claude outdated: settings.json untouched" $?
[ -L "$HOME/.claude/settings.json" ]; check "claude outdated: settings.json still a symlink" $?
! grep -q "^HOME=$HOME integration install claude" "$FAKE_HERDR_LOG"; check "claude outdated: install not run in the real HOME" $?
[ "$(installs)" = "integration install claude" ]; check "claude outdated: no sub agent installed" $?

# 2. Everything current, no sub agent: nothing is installed.
setup "current (v11)" "current (v4)" "not installed"
bash "$script" > /dev/null 2>&1
check "all current: exit 0" $?
[ -z "$(installs)" ]; check "all current: no install" $?
grep -q 'VERSION=10' "$HOME/.claude/hooks/herdr-agent-state.sh"; check "all current: hook untouched" $?

# 3. The sub agent's integration is installed in the real HOME (agy -> antigravity-cli).
setup "current (v11)" "not installed" "not installed"
set_sub agy
bash "$script" > /dev/null 2>&1
check "sub agy: exit 0" $?
grep -qx "HOME=$HOME integration install antigravity-cli" "$FAKE_HERDR_LOG"; check "sub agy: antigravity-cli installed" $?
! grep -q 'install codex' "$FAKE_HERDR_LOG"; check "sub agy: codex not installed" $?

setup "current (v11)" "not installed" "outdated (v1 < v2)"
set_sub codex
bash "$script" > /dev/null 2>&1
[ "$(installs)" = "integration install codex" ]; check "sub codex: codex installed" $?

# 4. When settings.json lacks a hook herdr wants, nothing is copied and the entry is shown.
setup "outdated (v10 < v11)" "current (v4)" "not installed"
printf '{"hooks":{}}\n' > "$tmp/dotfiles/settings.json"
out=$(bash "$script" 2>&1)
[ $? -eq 1 ]; check "settings missing hook: exit 1" $?
grep -q 'VERSION=10' "$HOME/.claude/hooks/herdr-agent-state.sh"; check "settings missing hook: hook not copied" $?
grep -q 'SessionStart' <<< "$out"; check "settings missing hook: event shown" $?

# 5. A new hook event in a newer herdr is also caught.
setup "outdated (v10 < v11)" "current (v4)" "not installed"
export FAKE_SETTINGS='{"hooks":{"SessionStart":[{"matcher":"x","hooks":[{"type":"command","command":"bash '"'"'HOMEDIR/.claude/hooks/herdr-agent-state.sh'"'"' session"}]}],"Stop":[{"hooks":[{"type":"command","command":"bash '"'"'HOMEDIR/.claude/hooks/herdr-agent-state.sh'"'"' stop"}]}]}}'
out=$(bash "$script" 2>&1)
[ $? -eq 1 ]; check "new event: exit 1" $?
grep -q 'Stop' <<< "$out"; check "new event: Stop shown" $?

# 6. A symlinked hook would write into whatever it points to (dotfiles): refuse.
setup "outdated (v10 < v11)" "current (v4)" "not installed"
mv "$HOME/.claude/hooks/herdr-agent-state.sh" "$tmp/dotfiles/hook.sh"
ln -s "$tmp/dotfiles/hook.sh" "$HOME/.claude/hooks/herdr-agent-state.sh"
bash "$script" > /dev/null 2>&1
[ $? -eq 1 ]; check "symlinked hook: exit 1" $?
grep -q 'VERSION=10' "$tmp/dotfiles/hook.sh"; check "symlinked hook: target untouched" $?

# 7. --dry-run installs and copies nothing.
setup "outdated (v10 < v11)" "not installed" "not installed"
set_sub agy
out=$(bash "$script" --dry-run 2>&1)
check "dry-run: exit 0" $?
[ -z "$(installs)" ]; check "dry-run: no install" $?
grep -q 'VERSION=10' "$HOME/.claude/hooks/herdr-agent-state.sh"; check "dry-run: hook untouched" $?
grep -q 'antigravity-cli' <<< "$out"; check "dry-run: says what it would install" $?

# 8. With CLAUDE_CONFIG_DIR (which herdr follows), the scratch install still stays out of the
#    real settings.json, and the hook in CLAUDE_CONFIG_DIR is the one updated.
setup "outdated (v10 < v11)" "current (v4)" "not installed"
mv "$HOME/.claude" "$tmp/claude-config"
export CLAUDE_CONFIG_DIR="$tmp/claude-config"
before=$(cat "$tmp/dotfiles/settings.json")
bash "$script" > /dev/null 2>&1
check "CLAUDE_CONFIG_DIR: exit 0" $?
[ "$(cat "$tmp/dotfiles/settings.json")" = "$before" ]; check "CLAUDE_CONFIG_DIR: settings.json untouched" $?
[ -L "$CLAUDE_CONFIG_DIR/settings.json" ]; check "CLAUDE_CONFIG_DIR: settings.json still a symlink" $?
grep -q 'VERSION=11' "$CLAUDE_CONFIG_DIR/hooks/herdr-agent-state.sh"; check "CLAUDE_CONFIG_DIR: hook updated there" $?
unset CLAUDE_CONFIG_DIR

# 9. A bad sub_agent or argument is exit 2.
setup "current (v11)" "current (v4)" "not installed"
set_sub gemini
bash "$script" > /dev/null 2>&1
[ $? -eq 2 ]; check "bad sub_agent: exit 2" $?
bash "$script" --bogus > /dev/null 2>&1
[ $? -eq 2 ]; check "bad argument: exit 2" $?

exit "$fails"
