#!/usr/bin/env bash
# Start Chrome for Testing with a CDP port for playwright-cli (a no-op when one already answers).
# Installs Chrome for Testing under ~/.local/share/chrome-for-testing (user permission only) when it is missing.
# The everyday Chrome.app is never used: two instances of the same app make macOS hand links to the
# wrong one. The browser starts in the background (open -g) so it does not steal focus.
#
# Usage: cdp-chrome.sh [--headless] [--profile <name>] [--chrome-arg <flag>]... [--install] [port=9222]
#   --profile  profile dir name under ~/.local/share/chrome-cdp/ (default: default). Logins live there.
#   --chrome-arg  extra Chrome flag, repeatable (e.g. --proxy-server=http://host:8889). Applied only when this
#              call starts the browser; a browser that is already running is left as it is.
#   --install  install Chrome for Testing when missing (otherwise exit 1 with the command to run)
# Exit: 0 running / 1 not installed / 2 CDP did not answer / 64 bad arguments
set -euo pipefail

headless=0 install=0 port=9222 profile=default
extra=()
while [ $# -gt 0 ]; do
  case "$1" in
    --headless) headless=1 ;;
    --install) install=1 ;;
    --chrome-arg) extra+=("${2:?--chrome-arg needs a flag}"); shift ;;
    --profile) profile="${2:?--profile needs a name}"; shift ;;
    [0-9]*) port="$1" ;;
    *) echo "Usage: $0 [--headless] [--profile <name>] [--chrome-arg <flag>]... [--install] [port=9222]" >&2; exit 64 ;;
  esac
  shift
done
case "$profile" in *[!A-Za-z0-9._-]*|"") echo "bad profile name: $profile" >&2; exit 64 ;; esac
case "$port" in *[!0-9]*|"") echo "bad port: $port" >&2; exit 64 ;; esac

root="$HOME/.local/share/chrome-for-testing"
profile_dir="$HOME/.local/share/chrome-cdp/$profile"

find_cft() {
  # Only the build that matches this CPU; the newest version wins (sort -V, not glob order).
  local pat
  case "$(uname -m)" in
    arm64) pat="$root/chrome/mac_arm-*/chrome-mac-arm64/Google Chrome for Testing.app" ;;
    *) pat="$root/chrome/mac-*/chrome-mac-x64/Google Chrome for Testing.app" ;;
  esac
  compgen -G "$pat" >/dev/null || return 0
  compgen -G "$pat" | sort -V | tail -n 1 | tr -d '\n'
}

cft="$(find_cft)"
if [ -z "$cft" ]; then
  cmd="npx -y @puppeteer/browsers install chrome@stable --path $root"
  if [ "$install" = 1 ]; then
    $cmd >&2
    cft="$(find_cft)"
  else
    echo "Chrome for Testing not found. Install (no admin rights needed): $cmd  (or rerun with --install)" >&2
    exit 1
  fi
  [ -n "$cft" ] || { echo "install finished but the app was not found under $root" >&2; exit 1; }
fi

cdp_up() { curl -s -m 2 "http://127.0.0.1:$port/json/version" >/dev/null 2>&1; }

started=0
if ! cdp_up; then
  started=1
  mkdir -p "$profile_dir"
  chmod 700 "$profile_dir"
  args=(--remote-debugging-port="$port" --user-data-dir="$profile_dir" --profile-directory=Default
    --disable-blink-features=AutomationControlled --no-first-run --no-default-browser-check)
  [ "$headless" = 1 ] && args+=(--headless=new)
  [ "${#extra[@]}" -gt 0 ] && args+=("${extra[@]}")
  open -g -n -a "$cft" --args "${args[@]}"
  for _ in $(seq 1 20); do
    cdp_up && break
    python3 -c 'import time; time.sleep(0.5)'
  done
fi
cdp_up || { echo "CDP did not answer on port $port" >&2; exit 2; }
if [ "$started" = 1 ]; then
  echo "CDP ready: http://127.0.0.1:$port (profile: $profile_dir)"
else
  echo "CDP ready: http://127.0.0.1:$port (already running; its profile and mode were not checked)"
fi
