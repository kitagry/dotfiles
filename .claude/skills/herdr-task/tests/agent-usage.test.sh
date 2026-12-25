#!/usr/bin/env bash
# Tests for scripts/agent-usage.py with fixture transcripts (no real ~/.claude or ~/.codex is read).
set -uo pipefail

SCRIPT="$(cd "$(dirname "$0")/../scripts" && pwd)/agent-usage.py"
T=$(mktemp -d "${TMPDIR:-/tmp}/agent-usage-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
pass=0 fail=0
check() { # check <name> <condition exit status>
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi
}
has() { grep -q -- "$1" "$T/out"; }

# Fixture files get a real mtime, so "now" has to be real too; timestamps are made relative to it.
NOW=$(date +%s)
iso_ago() { python3 -c "import sys,datetime as d;print((d.datetime.fromtimestamp($NOW-$1,d.timezone.utc)).strftime('%Y-%m-%dT%H:%M:%SZ'))"; }
T1=$(iso_ago 3600) T2=$(iso_ago 3599) T3=$(iso_ago 1800)
export AGENT_USAGE_NOW=$NOW
export CLAUDE_PROJECTS_DIR="$T/claude" CODEX_SESSIONS_DIR="$T/codex" XDG_CONFIG_HOME="$T/cfg"
mkdir -p "$T/claude/p" "$T/codex/s" "$T/cfg/herdr-task"
printf 'sub_agent=codex\n' >"$T/cfg/herdr-task/config"

# Claude: one response written twice (two content blocks) must count once. weight = 1000*5 + 100 + 0 + 100000/10
cat >"$T/claude/p/s.jsonl" <<JSON
{"type":"assistant","timestamp":"$T1","message":{"id":"m1","usage":{"output_tokens":1000,"input_tokens":100,"cache_creation_input_tokens":0,"cache_read_input_tokens":100000}}}
{"type":"assistant","timestamp":"$T2","message":{"id":"m1","usage":{"output_tokens":1000,"input_tokens":100,"cache_creation_input_tokens":0,"cache_read_input_tokens":100000}}}
JSON

codex_session() { # codex_session <total output> <primary used%> <secondary used%> <reached|null> <resets_at>
  local reached="null"; [ "$4" != null ] && reached="\"$4\""
  cat >"$T/codex/s/rollout-a.jsonl" <<JSON
{"timestamp":"$T3","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":2000,"cached_input_tokens":1000,"output_tokens":$1}},"rate_limits":{"primary":{"used_percent":$2,"window_minutes":300,"resets_at":$5},"secondary":{"used_percent":$3,"window_minutes":10080,"resets_at":${6:-$5}},"plan_type":"team","rate_limit_reached_type":$reached}}}
JSON
}
FUTURE=$((NOW + 3600)) PAST=$((NOW - 3600))

run() { python3 -I "$SCRIPT" "$@" >"$T/out" 2>"$T/err"; }

# Claude weight = 5000 + 100 + 10000 = 15100. codex weight = 100*5 + 1000 + 100 = 1600 -> share 9.6%.
codex_session 100 10 5 null $FUTURE
run --json
check "claude counts a response once" $(python3 -c "import json;print(0 if json.load(open('$T/out'))['claude']['weight']==15100 else 1)")
check "codex share" $(python3 -c "import json;print(0 if json.load(open('$T/out'))['sub_share_percent']==9.6 else 1)")
run pick
check "pick: below target -> codex" $(has '^codex ' && echo 0 || echo 1)

printf 'sub_agent=codex\ncodex_share_target=5\n' >"$T/cfg/herdr-task/config"
run pick
check "pick: share over the configured target -> claude" $(has '^claude .*target 5%' && echo 0 || echo 1)
printf 'sub_agent=codex\n' >"$T/cfg/herdr-task/config"

codex_session 100 85 5 null $FUTURE
run pick
check "pick: 5h window near full -> claude" $(has '^claude .*five_hour' && echo 0 || echo 1)

codex_session 100 10 90 null $FUTURE
run pick
check "pick: weekly window near full -> claude" $(has '^claude .*weekly' && echo 0 || echo 1)

codex_session 100 100 5 primary $FUTURE
run pick
check "pick: limit reached -> claude" $(has '^claude .*reached' && echo 0 || echo 1)
run brief
check "brief shows REACHED" $(has 'REACHED' && echo 0 || echo 1)

# The window reset after the last event: the old 100% no longer counts.
codex_session 100 100 90 primary $PAST
run pick
check "pick: reset window -> codex" $(has '^codex ' && echo 0 || echo 1)

# A session that began before the window: only what it used inside the window counts (cumulative totals).
OLD=$(iso_ago 864000)
cat >"$T/codex/s/rollout-a.jsonl" <<JSON
{"timestamp":"$OLD","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":2000,"cached_input_tokens":1000,"output_tokens":900}}}}
{"timestamp":"$T3","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":2000,"cached_input_tokens":1000,"output_tokens":1000}}}}
JSON
run --json
check "codex: session older than the window counts only the delta" $(python3 -c "import json;print(0 if json.load(open('$T/out'))['sub']['out']==100 else 1)")

# A plan with only a weekly window (primary = 10080 minutes, no secondary): it is the weekly one.
cat >"$T/codex/s/rollout-a.jsonl" <<JSON
{"timestamp":"$T3","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":2000,"cached_input_tokens":1000,"output_tokens":100}},"rate_limits":{"primary":{"used_percent":85,"window_minutes":10080,"resets_at":$FUTURE},"secondary":null,"plan_type":"self_serve_business_prolite","rate_limit_reached_type":null}}}
JSON
run --json status
check "weekly-only plan: the window is reported as weekly" $(python3 -c "import json;l=json.load(open('$T/out'))['sub']['limits'];print(0 if l['weekly'].get('used_percent')==85 and not l['five_hour'] else 1)")
run pick
check "weekly-only plan: 85% -> claude" $(has '^claude .*weekly' && echo 0 || echo 1)
run brief
check "weekly-only plan: brief shows week, not 5h" $(has 'week 85%' && ! has '5h' && echo 0 || echo 1)

# Logs without window_minutes: primary is the 5 hour window, secondary the weekly one (by position).
cat >"$T/codex/s/rollout-a.jsonl" <<JSON
{"timestamp":"$T3","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":2000,"cached_input_tokens":1000,"output_tokens":100}},"rate_limits":{"primary":{"used_percent":10,"resets_at":$FUTURE},"secondary":{"used_percent":20,"resets_at":$FUTURE},"plan_type":"team","rate_limit_reached_type":null}}}
JSON
run --json status
check "no window_minutes: windows named by position" $(python3 -c "import json;l=json.load(open('$T/out'))['sub']['limits'];print(0 if l['five_hour'].get('used_percent')==10 and l['weekly'].get('used_percent')==20 else 1)")

printf 'primary_agent=codex\nsub_agent=codex\nsub_share_target=0\n' >"$T/cfg/herdr-task/config"
codex_session 100 85 95 null $FUTURE
run pick && has '^codex '
check "primary ignores share and near limits" $?
for limit in '100 5 null' '5 100 null' '5 5 primary'; do
  codex_session 100 $limit $FUTURE
  ! run pick && [ ! -s "$T/out" ] && grep -q 'limit' "$T/err"
  check "primary stops at limit: $limit" $?
done
codex_session 100 100 100 primary $PAST
run pick && has '^codex '
check "primary resumes after reset" $?

codex_session 100 100 5 primary $PAST $FUTURE
run pick && has '^codex '
check "primary resumes after the exhausted primary window resets" $?
codex_session 100 5 100 secondary $FUTURE $PAST
run pick && has '^codex '
check "primary resumes after the exhausted secondary window resets" $?
codex_session 100 5 5 secondary $PAST $FUTURE
! run pick && grep -q 'secondary' "$T/err"
check "primary blocks while the exhausted secondary window is live" $?
echo 'primary_agent=codex' > "$T/cfg/herdr-task/config"
run pick && has '^claude '
check "primary requires matching sub agent" $?

# No sub agent (empty config, unknown value, no file): Claude only, codex logs are not read.
for cfg in '' 'sub_agent=gemini'; do
  printf '%s\n' "$cfg" >"$T/cfg/herdr-task/config"
  run pick
  check "no sub agent ('$cfg'): claude" $(has '^claude .*no sub agent' && echo 0 || echo 1)
  run status
  check "no sub agent ('$cfg'): status shows no codex figures" $(has 'limits\|share\|target' && echo 1 || echo 0)
  run --json status
  check "no sub agent ('$cfg'): json sub is null" $(python3 -c "import json;print(0 if json.load(open('$T/out'))['sub'] is None else 1)")
done
rm -f "$T/cfg/herdr-task/config"
run pick
check "no config file: claude" $(has '^claude ' && echo 0 || echo 1)

# agy: steps against Claude's turns, from conversation_summaries.db. Claude has 1 turn here.
printf 'sub_agent=agy\n' >"$T/cfg/herdr-task/config"
export AGY_DB="$T/agy.db"
agy_db() { # agy_db <recent steps> <old steps>
  rm -f "$AGY_DB"
  python3 - "$AGY_DB" "$1" "$2" "$(iso_ago 3600)" "$(iso_ago $((30 * 86400)))" <<'PY'
import sqlite3, sys
db, recent, old, t_recent, t_old = sys.argv[1:]
con = sqlite3.connect(db)
con.execute("create table conversation_summaries (conversation_id text primary key, step_count integer, last_modified_time datetime)")
con.execute("insert into conversation_summaries values ('a', ?, ?)", (int(recent), t_recent.replace("T", " ").rstrip("Z")))
con.execute("insert into conversation_summaries values ('b', ?, ?)", (int(old), t_old))
con.commit()
PY
}
agy_db 1 500
run --json status
check "agy: only conversations inside the window count" $(python3 -c "import json;print(0 if json.load(open('$T/out'))['sub']['steps']==1 else 1)")
run pick
check "agy: share over target -> claude" $(has '^claude .*agy share' && echo 0 || echo 1)
agy_db 0 500
run pick
check "agy: no recent steps -> agy" $(has '^agy ' && echo 0 || echo 1)
run brief
check "agy: brief says by steps, limits unknown" $(has 'by steps' && has 'limits unknown' && echo 0 || echo 1)
check "agy: brief has no codex" $(has 'codex' && echo 1 || echo 0)
rm -f "$AGY_DB"
run pick
check "agy: no db -> agy, no crash" $(has '^agy ' && echo 0 || echo 1)
unset AGY_DB
printf 'sub_agent=codex\n' >"$T/cfg/herdr-task/config"

rm -rf "$T/codex" "$T/claude"
printf 'sub_agent=codex\n' >"$T/cfg/herdr-task/config"
run pick
check "pick: no logs at all -> codex, no crash" $(has '^codex ' && echo 0 || echo 1)

# At 50%, including the older sample reverses the choice.
mkdir -p "$T/codex" "$T/claude"
printf 'sub_agent=codex\nsub_share_target=50\n' >"$T/cfg/herdr-task/config"
boundary=$(iso_ago 259200)
outside=$(iso_ago 259201)
cat >"$T/claude/window.jsonl" <<JSON
{"type":"assistant","timestamp":"$boundary","message":{"id":"boundary","usage":{"output_tokens":100}}}
JSON
cat >"$T/codex/window.jsonl" <<JSON
{"timestamp":"$outside","payload":{"type":"token_count","info":{"total_token_usage":{"output_tokens":200}}}}
{"timestamp":"$T3","payload":{"type":"token_count","info":{"total_token_usage":{"output_tokens":250}}}}
JSON
for cmd in status brief; do
  run "$cmd"
  has '^agents 3d: codex 33.3% (target 50%)'; check "$cmd uses a rolling 72 hours" $?
  run "$cmd" --days 7
  has '^agents 7d: codex 71.4%'; check "$cmd honors --days" $?
done
run pick
has '^codex .*33.3%'; check "pick uses the same window" $?
run pick --days 7
has '^claude .*71.4%'; check "pick honors --days" $?

# A weekly limit can remain active after its session leaves the share window.
cat >"$T/codex/limits.jsonl" <<JSON
{"timestamp":"$outside","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":90,"window_minutes":10080,"resets_at":$FUTURE}}}}
JSON
python3 -c 'import os,sys; os.utime(sys.argv[1], (int(sys.argv[2]),)*2)' "$T/codex/limits.jsonl" "$((NOW - 259201))"
run pick
has '^claude .*weekly'; check "old session still supplies a live weekly limit" $?

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
