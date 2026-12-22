#!/usr/bin/env bash
# Lists the comment lines a diff adds and their share of all added lines, so they can be reviewed
# (and mostly deleted) before commit / PR. Heuristic: a line whose first token is a comment marker.
#
# Usage: comment-stats.sh [base]   (default: merge-base with origin/HEAD; includes uncommitted changes)
set -uo pipefail
base="${1:-$(git merge-base HEAD "$(git symbolic-ref --short refs/remotes/origin/HEAD 2> /dev/null || echo origin/main)" 2> /dev/null || echo HEAD)}"
{
  git diff "$base" --unified=0 --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/
  # New files are untracked until `git add`, so `git diff` alone would skip their comments
  while IFS= read -r f; do
    git diff --no-index --unified=0 --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ -- /dev/null "$f"
  done < <(git ls-files --others --exclude-standard)
} | awk '
  /^diff / { inhunk = 0; next }
  !inhunk && /^\+\+\+ / { file = substr($0, 7); next }
  /^@@/ { inhunk = 1; split($3, a, ","); line = substr(a[1], 2) + 0; next }
  /^\+/ {
    added++
    t = substr($0, 2); sub(/^[ \t]+/, "", t)
    if (t ~ /^(\/\/|#|--|\/\*|\*[ \/]|\*$|"""|<!--)/ && t !~ /^#!/ && t !~ /^\/\/go:/ && t !~ /^#(include|define|if|endif)/) {
      c++; printf "%s:%d: %s\n", file, line, t
    }
    line++
  }
  END {
    if (added > 0) printf "comment lines added: %d / %d (%d%%)\n", c, added, c * 100 / added
  }'
