#!/usr/bin/env bash
set -euo pipefail
skill=$(cd "$(dirname "$0")/.." && pwd)/SKILL.md
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export HOME="$work" HERDR_TASKS_ROOT="$work/tasks" PATH="$work/bin:$PATH"
cd "$work"
mkdir -p bin tasks/demo
printf '%s\n' '#!/bin/sh' "echo '{\"result\":{\"workspaces\":[]}}'" >bin/herdr
chmod +x bin/herdr
touch tasks/demo/TASK.md
src=tasks/demo/ACTIONS.md
for state in blocked answered; do
  sed -n "/^<!-- blocked -->$/,/^<!-- end -->$/p" "$skill" | sed '1,2d;$d' >example
  if [[ $state == answered ]]; then
    sed 's/🚧 //' example >"$src"
  else
    cp example "$src"
  fi
  test "$(grep -c '^## ' "$src")" = 5
  htask actions lint "$src"
  if [[ -n ${MARKS_LINT:-} ]]; then "$MARKS_LINT" tasks; fi
  htask actions build --board-url https://example.org/board
  for file in tasks/ACTIONS{,.compact}.md; do
    test "$(grep -Fc 'demo#3' "$file")" = 1
    grep -Fq '[sample#42](https://github.com/example/sample/pull/42)' "$file"
    if [[ $state == blocked ]]; then
      test "$(grep -c 🚧 "$file")" = 1
      grep -q 'demo#3.* 🚧 ' "$file"
    else
      if grep -q 🚧 "$file"; then exit 1; fi
    fi
  done
done
