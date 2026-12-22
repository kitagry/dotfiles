#!/usr/bin/env bash
# Run: bash tests/comment-stats.test.sh
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL="$tmp/gc" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
cd "$tmp" && git init -q -b main . && printf 'a=1\n' > f.sh && git add . && git commit -qm a
printf 'a=1\n# why\nb=2\n#!/x\n' > f.sh
out=$(bash "$here/../scripts/comment-stats.sh" HEAD)
[[ "$out" == *"f.sh:2: # why"* ]] && [[ "$out" == *"comment lines added: 1 / 3 (33%)"* ]] && echo "ok   counts comments" || { echo "FAIL $out"; exit 1; }
printf '# fresh\nx=1\n' > new.sh
out=$(bash "$here/../scripts/comment-stats.sh" HEAD)
[[ "$out" == *"new.sh:1: # fresh"* ]] && echo "ok   counts untracked files" || { echo "FAIL $out"; exit 1; }
