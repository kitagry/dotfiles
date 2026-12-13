#!/usr/bin/env bash
# Thin wrapper around `herdr pane read` to peek at a pane's recent output.
# Not `herdr agent read`: it returned nothing for an agy pane stuck at agy's
# trust dialog (herdr 0.9.5), and the screen is what we need then.
# Only used when the task flow hits a "did not go to working" fallback and we
# need to inspect what the new Claude actually saw.
#
# Usage: read-pane.sh <pane_id> [lines=30]
#   <pane_id> may also be an agent name, which `herdr agent read` used to take.
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "usage: $0 <pane_id> [lines]" >&2
  exit 2
fi

pane="$1"
lines="${2:-30}"
if ! out=$(herdr pane read "$pane" --lines "$lines" 2>&1); then
  # Not a pane id (pane_not_found): read it as an agent name instead.
  exec herdr agent read "$pane" --lines "$lines"
fi
# In a new pane whose TUI draws at the top of a tall screen (agy's trust
# dialog), the last <lines> recent rows are all blank; the screen has the text.
# The whole screen, not --lines: that keeps the bottom rows, which are blank too.
# Keep the blank read if this one fails (e.g. the pane closed in between).
if ! printf '%s' "$out" | grep -q '[^[:space:]]' \
  && visible=$(herdr pane read "$pane" --source visible 2>/dev/null); then
  out=$visible
fi
printf '%s\n' "$out"
