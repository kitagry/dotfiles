#!/usr/bin/env bash
# Build deck.pptx from build.js and publish it as a Google Slides file.
#
# - First run: creates a new Google Slides file (converted from the pptx) in the
#   given Drive folder and records its fileId in <deck-dir>/.gslides_id.
# - Later runs: replaces the content of that same file, so the URL and sharing
#   settings are kept (comments anchored to replaced content may be lost).
#   The run aborts unless that file is a Google Slides file named <title>, so a
#   deck dir copied from another talk cannot overwrite that talk's deck.
#
# Usage:
#   publish.sh <deck-dir> <title> [parent-folder-id]
#
#   deck-dir          directory containing build.js (writes deck.pptx there)
#   title             Google Slides file name (set when creating, checked when updating)
#   parent-folder-id  Drive folder to create the file in (used only when creating;
#                     omitted = My Drive root)
#
# Requires: node (+ pptxgenjs installed in deck-dir), gws, jq

set -euo pipefail

if [ $# -lt 2 ]; then
  echo "usage: $0 <deck-dir> <title> [parent-folder-id]" >&2
  exit 2
fi

DIR="$(cd "$1" && pwd)"
TITLE="$2"
PARENT="${3:-}"
PPTX="$DIR/deck.pptx"
ID_FILE="$DIR/.gslides_id"

PPTX_MIME="application/vnd.openxmlformats-officedocument.presentationml.presentation"
GSLIDES_MIME="application/vnd.google-apps.presentation"

echo "==> node build.js -> deck.pptx"
(cd "$DIR" && node build.js)

if [ -s "$ID_FILE" ]; then
  FILE_ID="$(tr -d '[:space:]' < "$ID_FILE")"
  if ! CUR="$(gws drive files get \
    --params "$(jq -nc --arg id "$FILE_ID" '{fileId: $id, fields: "name,mimeType,trashed", supportsAllDrives: true}')")"; then
    echo "ERROR: cannot read the file $FILE_ID recorded in $ID_FILE (deleted, or no access?):" >&2
    printf '%s\n' "$CUR" >&2
    echo "       Remove $ID_FILE to create a new file instead." >&2
    exit 1
  fi
  CUR_NAME="$(printf '%s' "$CUR" | jq -r '.name')"
  CUR_MIME="$(printf '%s' "$CUR" | jq -r '.mimeType')"
  CUR_TRASHED="$(printf '%s' "$CUR" | jq -r '.trashed')"
  if [ "$CUR_MIME" != "$GSLIDES_MIME" ] || [ "$CUR_NAME" != "$TITLE" ] || [ "$CUR_TRASHED" = "true" ]; then
    echo "ERROR: $ID_FILE points to \"$CUR_NAME\" ($CUR_MIME, trashed=$CUR_TRASHED), not the Google Slides file \"$TITLE\"." >&2
    echo "       If this deck dir was copied from another talk, remove $ID_FILE." >&2
    echo "       If the file was renamed in Drive, pass its current name as <title>." >&2
    exit 1
  fi
  echo "==> updating existing Google Slides: $FILE_ID ($CUR_NAME)"
  if ! RESP="$(gws drive files update \
    --params "$(jq -nc --arg id "$FILE_ID" '{fileId: $id, supportsAllDrives: true}')" \
    --upload "$PPTX" \
    --upload-content-type "$PPTX_MIME")"; then
    echo "ERROR: update failed:" >&2
    printf '%s\n' "$RESP" >&2
    exit 1
  fi
else
  echo "==> creating Google Slides: $TITLE"
  BODY="$(jq -nc --arg name "$TITLE" --arg mime "$GSLIDES_MIME" --arg parent "$PARENT" \
    '{name: $name, mimeType: $mime} + (if $parent == "" then {} else {parents: [$parent]} end)')"
  # set -e would exit on a failed gws before the error body (printed on stdout) is shown.
  RESP="$(gws drive files create \
    --params '{"supportsAllDrives": true}' \
    --json "$BODY" \
    --upload "$PPTX" \
    --upload-content-type "$PPTX_MIME")" || true
  FILE_ID="$(printf '%s' "$RESP" | jq -r '.id // empty' 2>/dev/null || true)"
  if [ -z "$FILE_ID" ]; then
    echo "ERROR: could not get fileId from the response:" >&2
    printf '%s\n' "$RESP" >&2
    exit 1
  fi
  printf '%s\n' "$FILE_ID" > "$ID_FILE"
  echo "    saved fileId to $ID_FILE"
fi

echo "==> done: https://docs.google.com/presentation/d/$FILE_ID/edit"
