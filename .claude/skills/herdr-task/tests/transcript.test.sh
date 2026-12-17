#!/usr/bin/env bash
# Tests for pane_transcript / last_assistant_text in lib.sh with Claude and codex transcripts.
# Run: bash tests/transcript.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
lib="$here/../scripts/lib.sh"
fails=0
check() { if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
mkdir -p "$tmp/bin" "$HOME/.claude/projects/p" "$HOME/.codex/sessions/2026/12/17"
cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
case "$1 $2" in
  "agent list") cat "$FAKE_AGENTS" ;;
  "pane get") printf '{"result":{"pane":{"cwd":"%s"}}}\n' "${FAKE_CWD:-/w/task}" ;;
  *) echo '{}' ;;
esac
FAKE
chmod +x "$tmp/bin/herdr"
export PATH="$tmp/bin:$PATH" FAKE_AGENTS="$tmp/agents.json"
t() { bash -c "source '$lib'; $1"; }

# Claude: session id -> projects jsonl; last assistant text.
cl="$HOME/.claude/projects/p/sid-claude.jsonl"
{
  echo '{"type":"user","message":{"content":"hi"}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"first"}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"second"}]}}'
} > "$cl"
echo '{"result":{"agents":[{"pane_id":"p1","agent":"claude","agent_session":{"value":"sid-claude"}}]}}' > "$FAKE_AGENTS"
[ "$(t 'pane_transcript p1')" = "$cl" ]; check "claude: transcript found by session id" $?
[ "$(t "last_assistant_text '$cl'")" = "second" ]; check "claude: last assistant text" $?
[ "$(t "last_assistant_text '$cl' 2")" = "second" ] && [ -z "$(t "last_assistant_text '$cl' 3")" ]; check "claude: skip lines" $?

# codex: rollout named with the session id; the reply is task_complete.last_agent_message.
cx="$HOME/.codex/sessions/2026/12/17/rollout-2026-12-17T10-00-00-sid-codex.jsonl"
{
  echo '{"type":"session_meta","payload":{"cwd":"/w/task","source":"cli"}}'
  echo '{"type":"event_msg","payload":{"type":"task_complete","last_agent_message":"codex one"}}'
  echo '{"type":"event_msg","payload":{"type":"token_count"}}'
  echo '{"type":"event_msg","payload":{"type":"task_complete","last_agent_message":"codex two\nline"}}'
  echo '{"type":"event_msg","payload":{"type":"task_complete","last_agent_message":null}}'
} > "$cx"
echo '{"result":{"agents":[{"pane_id":"p2","agent":"codex","agent_session":{"value":"sid-codex"}}]}}' > "$FAKE_AGENTS"
[ "$(t 'pane_transcript p2')" = "$cx" ]; check "codex: rollout found by session id" $?
[ "$(t "last_assistant_text '$cx'")" = "$(printf 'codex two\nline')" ]; check "codex: last non-empty task_complete message" $?
[ "$(t "last_assistant_text '$cx' 3")" = "$(printf 'codex two\nline')" ] && [ -z "$(t "last_assistant_text '$cx' 4")" ]; check "codex: skip lines" $?

# codex without a session id: the newest rollout started in the pane's cwd.
echo '{"result":{"agents":[{"pane_id":"p3","agent":"codex","agent_session":null}]}}' > "$FAKE_AGENTS"
other="$HOME/.codex/sessions/2026/12/17/rollout-2026-12-17T11-00-00-other.jsonl"
echo '{"type":"session_meta","payload":{"cwd":"/w/other","source":"cli"}}' > "$other"
# A newer exec / subagent rollout in the same cwd must not win.
sub="$HOME/.codex/sessions/2026/12/17/rollout-2026-12-17T12-00-00-sub.jsonl"
echo '{"type":"session_meta","payload":{"cwd":"/w/task","source":{"subagent":"review"}}}' > "$sub"
touch -t 202612171000 "$cx"
touch -t 202612171100 "$other"
touch -t 202612171200 "$sub"
[ "$(FAKE_CWD=/w/task t 'pane_transcript p3')" = "$cx" ]; check "codex: no session id falls back to the cwd" $?
[ -z "$(FAKE_CWD=/w/nowhere t 'pane_transcript p3')" ]; check "codex: no session id and no rollout for the cwd -> empty" $?

# A claude with no session id stays empty (no guessing).
echo '{"result":{"agents":[{"pane_id":"p4","agent":"claude","agent_session":null}]}}' > "$FAKE_AGENTS"
[ -z "$(t 'pane_transcript p4')" ]; check "claude: no session id -> empty" $?

exit "$fails"
