#!/usr/bin/env bash
set -euo pipefail
scripts=$(cd "$(dirname "$0")/../scripts" && pwd)
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
htask=$(command -v htask)
if [ "$(basename "$(readlink -f "$htask")")" = mise ]; then
  htask=$(mise which htask)
fi
export HOME="$tmp" HERDR_TASKS_ROOT="$tmp/tasks" PATH="$tmp/bin:$PATH"
mkdir -p "$tmp/bin" "$HERDR_TASKS_ROOT"
ln -s "$htask" "$tmp/bin/htask"
cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$HOME/calls"
echo '{"result":{"workspaces":[]}}'
FAKE
chmod +x "$tmp/bin/herdr"
cd "$HERDR_TASKS_ROOT"

fixture() {
  mkdir "$1"
  printf '# Task\n## Goal\n%b\n## Milestones\n%b\n## Notes\n' "${4-Ship}" "$2" > "$1/TASK.md"
  printf '%b\n' "${3-}" > "$1/ACTIONS.md"
}
done_item='- [x] M1 build'
fixture valid '<!-- plan -->\n- [X] M2 ship (after: M1, M3)\n- [x] M1 build\n- [x] M3 test\n~~~md\n## Milestones\n- [ ] M4 example\n~~~' '- **✅ 1 [M2] shipped**\n```\n- **🔴 2 example**\n- **🟠 3 example**\n```'
fixture empty '<!-- plan -->'
fixture pending '- [ ] M1 build' '- **⏳ 1 [M1] building**'
fixture malformed '- [x] M01 build'
fixture multiline '- [x] M1 build\n  continuation'
fixture duplicate '- [x] M1 build\n- [x] M1 test'
fixture cycle '- [x] M1 build (after: M2)\n- [x] M2 test (after: M1)'
fixture unknown '- [x] M1 build (after: M2)'
fixture repeated '- [x] M1 build (after: M2, M2)\n- [x] M2 test'
fixture broken '- [x] M1 build (after: )'
fixture nogoal "$done_item" '' '<!-- draft -->'
fixture goals "$done_item" '' 'Ship\n## Goal\nRelease'
fixture sections '## Milestones\n- [x] M1 build'
fixture waiting "$done_item" '- **⏳ 1 [M1] building**'
fixture blocked "$done_item" '- **🟠 1 🚧 [M1] approve**'
fixture unlinked "$done_item" '- **🟢 1 approve**'
fixture stale "$done_item" '- **✅ 1 [M2] shipped**'
fixture indent '    - [x] M1 build'
fixture spaces '- [x] M1  build'
fixture hidden '- [x] M1 build\n    ~~~\n- [ ] M2 test'
fixture invisible '- [ ] M1 build' '' '    ```'
fixture inline '- [ ] M1 build' '' '```run```'
fixture inlineaction "$done_item" '```sample```\n- **⏳ 1 [M1] waiting**'
fixture comment "$done_item" '' '<!--\ndraft\n-->'
fixture commentonly '- [x] M1 <!-- describe criterion -->'
fixture heading '- [x] M1 build <!--\n## Notes\n-->\n- [ ] M2 ship'
fixture multilinecomment '- [x] M1 build\n<!--\n## Notes\n-->\n- [ ] M2 ship'
fixture prefixed "$done_item" '- **✅ A1 [M9] shipped**'
fixture qualified "$done_item" '- **✅ sample#AB-10b [M9] shipped**'
fixture unnumbered "$done_item" '- **✅ [M9] shipped**'
fixture colonless '- [x] M1 build (after M2)'
fixture phrase '- [x] M1 verify startup (after deployment)'
fixture second "$done_item" '- **✅ 1 [M1] [M9] shipped**'
fixture trailing "$done_item" '- **✅ 1 shipped [M9]**'
fixture unfinished "$done_item" '' 'Ship\n~~~'
fixture truncated "$done_item" '~~~\n- **⏳ 1 [M1] waiting**'
fixture nodesc '- [x] M1 (after:M2)\n- [x] M2 test'
fixture compact '- [x] M1 ship (after:M2,M3)\n- [x] M2 test\n- [x] M3 build'
fixture comma '- [x] M1 ship (after: M2,M3)\n- [x] M2 test\n- [x] M3 build'
fixture gap '- [x] M1 ship (after:  M2)\n- [x] M2 test'
fixture decorated "- [ ] M1 build"
printf "## Goal\nShip\n## Milestones <!-- plan -->\n- [ ] M1 build\n" > decorated/TASK.md
touch -t 202001010000 */*.md
out=$(TIDY_NOW='2026-12-22 0935' bash "$scripts/archive-candidates.sh")
[[ "$out" == *'valid ['* ]]
fails=0
for dir in */; do
  task=${dir%/}
  [ "$task" != valid ] || continue
  if [[ "$out" == *" $task ["* ]]; then
    echo "FAIL candidate $task"
    fails=$((fails+1))
  fi
  : > "$HOME/calls"
  cp "$dir/TASK.md" "$tmp/original"
  for flag in '' --force; do
    if bash "$scripts/task-close.sh" "$task" ${flag:+"$flag"} > "$tmp/log" 2>&1 ||
       ! grep -q "Cannot close task" "$tmp/log" ||
       ! cmp -s "$dir/TASK.md" "$tmp/original" || [ -s "$HOME/calls" ] || [ -e _archive/*/*-"$task" ]; then
      echo "FAIL close $task $flag"
      fails=$((fails+1))
      break
    fi
  done
done
bash "$scripts/task-close.sh" valid
[ -f _archive/*/*-valid/TASK.md ]
exit "$fails"
