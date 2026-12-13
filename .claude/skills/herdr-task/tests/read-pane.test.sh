#!/usr/bin/env bash
# Tests for read-pane.sh with a fake `herdr` on PATH.
# Run: bash tests/read-pane.test.sh
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script="$here/../scripts/read-pane.sh"
fails=0

tmps=()
trap 'rm -rf "${tmps[@]}"' EXIT

setup() { # <recent text> <visible text>
  tmp=$(mktemp -d)
  tmps+=("$tmp")
  export FAKE_RECENT="$1" FAKE_VISIBLE="$2" FAKE_HERDR_LOG="$tmp/herdr.log"
  : > "$FAKE_HERDR_LOG"
  mkdir -p "$tmp/bin"
  cat > "$tmp/bin/herdr" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_HERDR_LOG"
case "$1 $2 $3" in
  "pane read p1")
    case " $* " in
      *" --source visible "*) printf '%s\n' "$FAKE_VISIBLE" ;;
      *) printf '%s\n' "$FAKE_RECENT" ;;
    esac ;;
  "pane read "*) echo '{"error":{"code":"pane_not_found"}}'; exit 1 ;;
  "agent read "*) echo "agent screen" ;;
esac
FAKE
  chmod +x "$tmp/bin/herdr"
  export PATH="$tmp/bin:$PATH"
}

check() { # <name> <condition exit code>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

# 1. Recent output is returned as is.
setup "line a" "screen"
[ "$(bash "$script" p1 5)" = "line a" ]; check "recent: returned" $?

# 2. When recent is only blank rows (agy's trust dialog in a new pane), the visible screen is read.
setup $'\n   \n' "Do you trust the contents of this project?"
[ "$(bash "$script" p1 5)" = "Do you trust the contents of this project?" ]; check "blank recent: falls back to visible" $?
grep -qx 'pane read p1 --source visible --lines 5' "$FAKE_HERDR_LOG"; check "blank recent: same line count" $?

# 2b. If the visible read fails, the blank recent read is kept rather than failing.
setup $'\n   \n' "unused"
sed -i 's/--source visible "\*) printf .*;;/--source visible "*) exit 1 ;;/' "$tmp/bin/herdr"
out=$(bash "$script" p1 5); rc=$?
[ "$rc" -eq 0 ] && ! grep -q '[^[:space:]]' <<< "$out"; check "blank recent + visible fails: blank, exit 0" $?

# 3. An agent name still works through herdr agent read.
setup "x" "y"
[ "$(bash "$script" some-agent)" = "agent screen" ]; check "agent name: agent read" $?

exit "$fails"
