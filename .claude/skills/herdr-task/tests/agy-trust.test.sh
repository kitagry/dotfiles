#!/usr/bin/env bash
# Tests for lib.sh's agy trust helpers: agy_trust_allowed and agy_untrust_path.
# Run: bash tests/agy-trust.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
lib="$here/../scripts/lib.sh"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() {
  # pwd -P: is_trusted resolves symlinks, and macOS $TMPDIR is under /var -> /private/var.
  tmp=$(cd "$(mktemp -d)" && pwd -P)
  tmps+=("$tmp")
  export HOME="$tmp/home" HERDR_TASKS_ROOT="$tmp/home/tasks"
  mkdir -p "$HOME/.gemini/antigravity-cli" "$HERDR_TASKS_ROOT/t1" "$tmp/ghq/org"
  git init -q "$tmp/ghq/org/repo"
  git -C "$tmp/ghq/org/repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q --allow-empty -m init
  git -C "$tmp/ghq/org/repo" worktree add -q -b wt "$HERDR_TASKS_ROOT/t1/repo"
  mkdir -p "$HERDR_TASKS_ROOT/t1/notes"
  echo '{"trustedWorkspaces":[]}' > "$HOME/.gemini/antigravity-cli/settings.json"
  echo '{}' > "$HOME/.claude.json"
}

trust() { # <claude-trusted path>...
  local args=() p
  for p in "$@"; do args+=(--arg "p$((${#args[@]} / 2))" "$p"); done
  jq -n '{projects: ($ARGS.named | to_entries | map({key: .value, value: {hasTrustDialogAccepted: true}}) | from_entries)}' \
    ${args[@]+"${args[@]}"} > "$HOME/.claude.json"
}

allowed() { # <path>
  (source "$lib" && agy_trust_allowed "$1") 2> /dev/null
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

# 1. The repo itself trusted by Claude: allowed, also through its linked worktree in the tasks root.
setup; trust "$tmp/ghq/org/repo"
allowed "$tmp/ghq/org/repo"; check "repo trusted: allowed" $?
allowed "$HERDR_TASKS_ROOT/t1/repo"; check "worktree of a trusted repo: allowed" $?

# 2. A ghq-side ancestor trusted: allowed.
setup; trust "$tmp/ghq/org"
allowed "$HERDR_TASKS_ROOT/t1/repo"; check "ghq-side ancestor: allowed" $?

# 3. Trusted only through the tasks root (a convenience for placing worktrees): not allowed.
setup; trust "$HERDR_TASKS_ROOT"
! allowed "$HERDR_TASKS_ROOT/t1/notes"; check "tasks root only: not allowed" $?
setup; trust "$HERDR_TASKS_ROOT/t1"
! allowed "$HERDR_TASKS_ROOT/t1/notes"; check "ancestor under the tasks root: not allowed" $?

# 4. Trusted only through an ancestor of the tasks root ($HOME, /): not allowed.
setup; trust "$tmp"
! allowed "$tmp/ghq/org/repo"; check "ancestor of the tasks root: not allowed" $?

# 5. A directory under the tasks root trusted by itself: allowed.
setup; trust "$HERDR_TASKS_ROOT" "$HERDR_TASKS_ROOT/t1/notes"
allowed "$HERDR_TASKS_ROOT/t1/notes"; check "itself trusted under the tasks root: allowed" $?

# 5b. The tasks root or $HOME itself, trusted by Claude for convenience: not allowed.
setup; trust "$HERDR_TASKS_ROOT" "$HOME"
! allowed "$HERDR_TASKS_ROOT"; check "tasks root itself: not allowed" $?
! allowed "$HOME"; check "HOME itself: not allowed" $?

# 6. Trusted by agy (not Claude): allowed.
setup
echo "{\"trustedWorkspaces\":[\"$tmp/ghq/org/repo\"]}" > "$HOME/.gemini/antigravity-cli/settings.json"
allowed "$HERDR_TASKS_ROOT/t1/repo"; check "repo trusted by agy: allowed" $?

# 7. agy_untrust_path drops only that entry, atomically, and keeps the rest.
setup
f="$HOME/.gemini/antigravity-cli/settings.json"
printf '{"model":"m","trustedWorkspaces":["/a","/w","/b"]}\n' > "$f"
chmod 640 "$f"
(source "$lib" && agy_untrust_path /w); check "untrust: exit 0" $?
[ "$(jq -c . "$f")" = '{"model":"m","trustedWorkspaces":["/a","/b"]}' ]; check "untrust: only that entry dropped" $?
mode=$(stat -c %a "$f" 2> /dev/null || stat -f %Lp "$f")
[ "$mode" = 640 ]; check "untrust: mode kept" $?
before=$(ls -li "$f")
(source "$lib" && agy_untrust_path /missing); check "untrust absent: exit 0" $?
[ "$(ls -li "$f")" = "$before" ]; check "untrust absent: file not rewritten" $?

# 8. No settings file or broken JSON: nothing happens, quietly.
setup
f="$HOME/.gemini/antigravity-cli/settings.json"
rm "$f"
err=$( (source "$lib" && agy_untrust_path /w) 2>&1); check "untrust no file: exit 0" $?
[ ! -e "$f" ] && [ -z "$err" ]; check "untrust no file: nothing written or said" $?
echo '{broken' > "$f"
(source "$lib" && agy_untrust_path /w) 2> /dev/null; check "untrust broken: exit 0" $?
[ "$(cat "$f")" = '{broken' ]; check "untrust broken: untouched" $?

exit "$fails"
