#!/usr/bin/env bash
# Tests for scripts/codex-model.sh with a fixture CODEX_HOME.
set -uo pipefail

SCRIPT="$(cd "$(dirname "$0")/../scripts" && pwd)/codex-model.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/codex-model-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
export CODEX_HOME="$T/codex"
mkdir -p "$CODEX_HOME"
pass=0 fail=0
check() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

cat >"$CODEX_HOME/models_cache.json" <<'JSON'
{"fetched_at":"2027-01-01T00:00:00Z","models":[
 {"slug":"gpt-hidden","display_name":"Hidden","visibility":"hide"},
 {"slug":"gpt-6-astra","display_name":"GPT-6-Astra","visibility":"list"},
 {"slug":"gpt-5.6-terra","display_name":"GPT-5.6-Terra","visibility":"list"}]}
JSON
cat >"$CODEX_HOME/config.toml" <<'TOML'
approvals_reviewer = "auto_review"
model = "gpt-6-astra"
model_reasoning_effort = "low"

[projects."/x"]
model = "not-the-top-level-one"
TOML

out=$(bash "$SCRIPT" list 2>&1)
grep -q '^\* gpt-6-astra' <<<"$out"; check "list marks the current model" $?
grep -q 'gpt-hidden' <<<"$out" && r=1 || r=0; check "list hides hidden models" $r
out=$(bash "$SCRIPT" find TERRA 2>&1)
grep -q 'gpt-5.6-terra' <<<"$out" && ! grep -q 'astra' <<<"$out"; check "find is case-insensitive and filters" $?

bash "$SCRIPT" set gpt-5.6-terra >"$T/out" 2>&1; check "set: exit 0" $?
grep -qx 'model = "gpt-5.6-terra"' "$CODEX_HOME/config.toml"; check "set: top-level model replaced" $?
grep -qx 'model = "not-the-top-level-one"' "$CODEX_HOME/config.toml"; check "set: model inside a table untouched" $?
grep -qx 'model = "gpt-6-astra"' "$CODEX_HOME/config.toml.bak"; check "set: backup keeps the old value" $?
grep -q 'was: gpt-6-astra' "$T/out"; check "set: says the old model" $?

cp "$CODEX_HOME/config.toml" "$T/before"
bash "$SCRIPT" set gpt-7-future >"$T/out" 2>&1
[ $? -eq 1 ]; check "set: unknown slug -> exit 1" $?
cmp -s "$T/before" "$CODEX_HOME/config.toml"; check "set: unknown slug leaves config alone" $?
bash "$SCRIPT" set gpt-hidden >"$T/out" 2>&1
[ $? -eq 1 ]; check "set: hidden model refused" $?

bash "$SCRIPT" set --force gpt-7-future >"$T/out" 2>&1; check "set --force: unknown slug accepted" $?
grep -qx 'model = "gpt-7-future"' "$CODEX_HOME/config.toml"; check "set --force: model written" $?
bash "$SCRIPT" set --force 'bad"slug' >"$T/out" 2>&1
[ $? -eq 2 ]; check "set --force: malformed slug refused" $?
bash "$SCRIPT" set --force >"$T/out" 2>&1
[ $? -eq 2 ]; check "set --force without a slug: usage" $?

printf 'model_reasoning_effort = "low"\n\n[projects."/x"]\n' >"$CODEX_HOME/config.toml"
bash "$SCRIPT" set gpt-6-astra >"$T/out" 2>&1
[ "$(sed -n 3p "$CODEX_HOME/config.toml")" = 'model = "gpt-6-astra"' ] && [ "$(sed -n 4p "$CODEX_HOME/config.toml")" = '[projects."/x"]' ]; check "set: no model line -> added before the first table" $?

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
