#!/usr/bin/env bash
# Tests for task-add-repo.sh's TASK.md line with a fake `herdr` on PATH.
# Run: bash tests/task-add-repo.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/task-add-repo.sh"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() {
  # pwd -P: is_trusted (lib.sh) resolves symlinks before looking the path up in .claude.json,
  # and macOS $TMPDIR is under /var -> /private/var.
  tmp=$(cd "$(mktemp -d)" && pwd -P)
  tmps+=("$tmp")
  export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config" HERDR_TASKS_ROOT="$tmp/tasks"
  mkdir -p "$tmp/bin" "$HOME" "$HERDR_TASKS_ROOT/t1"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
case "$1 $2" in
  "workspace list") echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"t1"}]}}' ;;
  "tab list") echo '{"result":{"tabs":[{"tab_id":"tab-task","label":"task"}]}}' ;;
  "tab create") echo '{"result":{"tab":{"tab_id":"t2"},"root_pane":{"pane_id":"p2"}}}' ;;
  *) echo '{}' ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$PATH"

  git init -q -b main "$tmp/repo"
  git -C "$tmp/repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q --allow-empty -m init
  jq -n --arg p "$tmp/repo" '{projects: {($p): {hasTrustDialogAccepted: true}}}' > "$HOME/.claude.json"
  printf '# t1\n\n## Repos\n\n## Done\n' > "$HERDR_TASKS_ROOT/t1/TASK.md"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

repo_line() {
  grep '^- `' "$HERDR_TASKS_ROOT/t1/TASK.md"
}

if ! command -v htask > /dev/null; then
  echo "FAIL htask is not installed; install it (mise up github:kitagry/htask) to run these tests"
  exit 1
fi

# 1. Without --agent on a machine with no sub agent, pick says claude: the line is as before.
setup
bash "$script" t1 "$tmp/repo" --base main > /dev/null 2>&1
check "no agent: exit 0" $?
[ "$(repo_line)" = "- \`repo\`: $tmp/repo (branch: \`t1\`, base: \`main\`)" ]; check "no agent: line unchanged" $?

# 2. --agent is written to the line.
setup
bash "$script" t1 "$tmp/repo" --base main --agent agy > /dev/null 2>&1
check "agy: exit 0" $?
[ "$(repo_line)" = "- \`repo\`: $tmp/repo (branch: \`t1\`, base: \`main\`, agent: agy)" ]; check "agy: line has agent: agy" $?

# 3. --agent sub is written as the agent it resolves to, so a restart picks the same one.
setup
mkdir -p "$XDG_CONFIG_HOME/herdr-task"
echo 'sub_agent=codex' > "$XDG_CONFIG_HOME/herdr-task/config"
bash "$script" t1 "$tmp/repo" --base main --agent sub > /dev/null 2>&1
repo_line | grep -q ", agent: codex)$"; check "sub: resolved to codex" $?

# 4. A bad --agent is an argument error before anything is created.
setup
bash "$script" t1 "$tmp/repo" --base main --agent sub > /dev/null 2>&1
[ $? -eq 2 ]; check "sub unset: exit 2" $?
[ ! -e "$HERDR_TASKS_ROOT/t1/repo" ]; check "sub unset: no worktree" $?

# 5. An agy tab's worktree is added to agy's trusted folders (the repo is trusted by Claude),
#    keeping the other entries and settings.
agy_settings() { printf '%s' "$HOME/.gemini/antigravity-cli/settings.json"; }
setup
mkdir -p "$(dirname "$(agy_settings)")"
printf '{"model":"m","trustedWorkspaces":["/a"],"permissions":{"allow":["x"]}}\n' > "$(agy_settings)"
chmod 640 "$(agy_settings)"
bash "$script" t1 "$tmp/repo" --base main --agent agy > /dev/null 2>&1
check "agy trust: exit 0" $?
[ "$(jq -c '.trustedWorkspaces' "$(agy_settings)")" = "[\"/a\",\"$HERDR_TASKS_ROOT/t1/repo\"]" ]; check "agy trust: worktree appended" $?
[ "$(jq -c '{model, permissions}' "$(agy_settings)")" = '{"model":"m","permissions":{"allow":["x"]}}' ]; check "agy trust: other settings kept" $?
mode=$(stat -c %a "$(agy_settings)" 2> /dev/null || stat -f %Lp "$(agy_settings)")
[ "$mode" = 640 ]; check "agy trust: file mode kept" $?
[ -z "$(find "$(dirname "$(agy_settings)")" -name 'settings.json.*')" ]; check "agy trust: no temp file left" $?

# 6. Adding the same folder again does not duplicate it.
(source "$here/../scripts/lib.sh" && agy_trust_path "$HERDR_TASKS_ROOT/t1/repo") > /dev/null 2>&1
[ "$(jq '[.trustedWorkspaces[] | select(. == "'"$HERDR_TASKS_ROOT/t1/repo"'")] | length' "$(agy_settings)")" -eq 1 ]; check "agy trust: no duplicate" $?

# 7. --agent sub that resolves to agy also trusts it.
setup
mkdir -p "$(dirname "$(agy_settings)")" "$XDG_CONFIG_HOME/herdr-task"
echo 'sub_agent=agy' > "$XDG_CONFIG_HOME/herdr-task/config"
echo '{}' > "$(agy_settings)"
bash "$script" t1 "$tmp/repo" --base main --agent sub > /dev/null 2>&1
[ "$(jq -c '.trustedWorkspaces' "$(agy_settings)")" = "[\"$HERDR_TASKS_ROOT/t1/repo\"]" ]; check "agy trust via sub: added" $?

# 8. No settings file or broken JSON: WARN, nothing written, the tab is still made.
setup
err=$(bash "$script" t1 "$tmp/repo" --base main --agent agy 2>&1 > /dev/null)
check "agy trust, no settings: exit 0" $?
grep -q 'WARN.*agy' <<< "$err"; check "agy trust, no settings: WARN" $?
[ ! -e "$(agy_settings)" ]; check "agy trust, no settings: not created" $?
setup
mkdir -p "$(dirname "$(agy_settings)")"
echo '{broken' > "$(agy_settings)"
err=$(bash "$script" t1 "$tmp/repo" --base main --agent agy 2>&1 > /dev/null)
check "agy trust, broken JSON: exit 0" $?
grep -q 'WARN.*agy' <<< "$err"; check "agy trust, broken JSON: WARN" $?
[ "$(cat "$(agy_settings)")" = '{broken' ]; check "agy trust, broken JSON: untouched" $?

# 8b. A repo trusted by Claude only through an ancestor of the tasks root is not trusted for agy;
#     the human is told to answer agy in the pane.
setup
jq -n --arg p "$tmp" '{projects: {($p): {hasTrustDialogAccepted: true}}}' > "$HOME/.claude.json"
mkdir -p "$(dirname "$(agy_settings)")"
echo '{"trustedWorkspaces":[]}' > "$(agy_settings)"
err=$(bash "$script" t1 "$tmp/repo" --base main --agent agy 2>&1 > /dev/null)
check "agy trust via tasks-root ancestor: exit 0" $?
[ "$(jq -c '.trustedWorkspaces' "$(agy_settings)")" = '[]' ]; check "agy trust via tasks-root ancestor: not added" $?
grep -q 'answer .* in the pane' <<< "$err"; check "agy trust via tasks-root ancestor: says to answer in the pane" $?

# 9. A claude tab leaves agy's settings alone.
setup
mkdir -p "$(dirname "$(agy_settings)")"
echo '{"trustedWorkspaces":[]}' > "$(agy_settings)"
bash "$script" t1 "$tmp/repo" --base main --agent claude > /dev/null 2>&1
[ "$(cat "$(agy_settings)")" = '{"trustedWorkspaces":[]}' ]; check "claude tab: agy settings untouched" $?

# 10. Without --agent the agent is agent-usage.py pick: codex on a codex machine whose share is
# under the target. It is recorded, and printed as AGENT= for start-agent.sh --agent "$AGENT".
auto_setup() { # <config lines...>
  setup
  mkdir -p "$XDG_CONFIG_HOME/herdr-task"
  printf '%s\n' "$@" > "$XDG_CONFIG_HOME/herdr-task/config"
  export CLAUDE_PROJECTS_DIR="$tmp/none-claude" CODEX_SESSIONS_DIR="$tmp/none-codex"
}
auto_setup sub_agent=codex
out=$(bash "$script" t1 "$tmp/repo" --base main 2>/dev/null)
repo_line | grep -q ", agent: codex)$"; check "auto: recorded as codex" $?
grep -qx "AGENT=codex" <<< "$out"; check "auto: AGENT=codex printed" $?

auto_setup sub_agent=codex sub_share_target=0
out=$(bash "$script" t1 "$tmp/repo" --base main 2>/dev/null)
[ "$(repo_line)" = "- \`repo\`: $tmp/repo (branch: \`t1\`, base: \`main\`)" ]; check "auto: share at target -> claude, not recorded" $?
grep -qx "AGENT=claude" <<< "$out"; check "auto: AGENT=claude printed" $?

auto_setup sub_agent=codex
out=$(bash "$script" t1 "$tmp/repo" --base main --agent claude 2>/dev/null)
[ "$(repo_line)" = "- \`repo\`: $tmp/repo (branch: \`t1\`, base: \`main\`)" ]; check "explicit --agent claude beats pick" $?

auto_setup sub_agent=agy
out=$(bash "$script" t1 "$tmp/repo" --base main 2>/dev/null)
grep -qx "AGENT=claude" <<< "$out"; check "auto: agy is never picked by default" $?
unset CLAUDE_PROJECTS_DIR CODEX_SESSIONS_DIR

auto_setup sub_agent=codex primary_agent=codex
bash "$script" t1 "$tmp/repo" --base main --agent claude >/dev/null 2>&1
repo_line | grep -q ', agent: claude)$'
check "primary: preserve explicit claude" $?

exit "$fails"
