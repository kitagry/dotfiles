#!/usr/bin/env bash
# Tests for setup_git_signing.sh together with the shared .config/git/config. HOME points at a
# temporary directory with a throwaway key, so the real ~/.config/git and ~/.ssh are never touched.
# usage: tests/setup-git-signing_test.sh
set -uo pipefail

for cmd in git ssh-keygen; do
  command -v "$cmd" >/dev/null || {
    echo "skip: $cmd is not installed"
    exit 0
  }
done

REPO="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/setup-git-signing-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
# The relative-key case compares against $PWD, which cd normalizes: macOS TMPDIR ends in "/", so
# T would keep a "//" that $PWD does not have.
T=$(cd "$T" && pwd -P) || exit 1
pass=0 fail=0

ok() {
  echo "ok: $1"
  pass=$((pass + 1))
}
ng() {
  echo "FAIL: $1"
  fail=$((fail + 1))
}

# new_home <name>: a fresh HOME with the shared git config where install.sh would link it.
new_home() {
  local h="$T/$1"
  mkdir -p "$h/.config/git" "$h/.ssh"
  ln -s "$REPO/.config/git/config" "$h/.config/git/config"
  echo "$h"
}

add_key() {
  ssh-keygen -q -t ed25519 -N '' -C test -f "$1/.ssh/id_ed25519"
}

# in_home <home> <cmd...>: run with only that HOME's global config.
in_home() {
  local h="$1"
  shift
  HOME="$h" GIT_CONFIG_GLOBAL="$h/.config/git/config" GIT_CONFIG_NOSYSTEM=1 "$@"
}

# setup <home> [VAR=value...]: run the script from the repo root. A GIT_SIGNING_KEY exported by
# the caller's shell is dropped so it can't change the default-key cases.
setup() {
  local h="$1"
  shift
  (cd "$REPO" && in_home "$h" env -u GIT_SIGNING_KEY "$@" bash ./setup_git_signing.sh)
}

# commit_in <home>: make a commit in a new repo under that HOME and print the repo path.
commit_in() {
  local r="$1/repo"
  in_home "$1" git init -q "$r" &&
    in_home "$1" git -C "$r" commit -q --allow-empty -m test &&
    echo "$r"
}

# --- key present: commits are signed and verify against allowed_signers
h=$(new_home with-key)
add_key "$h"
setup "$h" >/dev/null
if r=$(commit_in "$h"); then
  ok "commit succeeds with a key"
  sig=$(in_home "$h" git -C "$r" log -1 --format=%G?)
  [[ "$sig" == "G" ]] && ok "commit is signed and verified (%G?=$sig)" || ng "expected %G?=G, got '$sig'"
  in_home "$h" git -C "$r" log -1 --show-signature 2>&1 | grep -q 'Good "git" signature' &&
    ok "log --show-signature reports a good signature" || ng "log --show-signature did not report a good signature"
else
  ng "commit failed with a key"
fi
[[ "$(in_home "$h" git config --get user.signingkey)" == "$h/.ssh/id_ed25519.pub" ]] &&
  ok "user.signingkey is the absolute public key path" || ng "user.signingkey is wrong"

# --- re-running is idempotent
cp "$h/.config/git/config.local" "$T/before.local"
cp "$h/.config/git/allowed_signers" "$T/before.signers"
setup "$h" >/dev/null
cmp -s "$T/before.local" "$h/.config/git/config.local" && cmp -s "$T/before.signers" "$h/.config/git/allowed_signers" &&
  ok "re-running changes nothing" || ng "re-running changed config.local or allowed_signers"

# --- no key: nothing is written and unsigned commits still work
h=$(new_home no-key)
setup "$h" >/dev/null
[[ ! -e "$h/.config/git/config.local" ]] && ok "no config.local without a key" || ng "config.local was created without a key"
if r=$(commit_in "$h"); then
  sig=$(in_home "$h" git -C "$r" log -1 --format=%G?)
  [[ "$sig" == "N" ]] && ok "unsigned commit succeeds without a key" || ng "expected %G?=N, got '$sig'"
else
  ng "commit failed without a key"
fi

# --- opt-out: GIT_SIGNING_KEY=none or empty skips setup even when a key exists
for v in none ''; do
  h=$(new_home "opt-out-${v:-empty}")
  add_key "$h"
  setup "$h" GIT_SIGNING_KEY="$v" >/dev/null
  [[ ! -e "$h/.config/git/config.local" ]] && ok "GIT_SIGNING_KEY='$v' opts out" || ng "GIT_SIGNING_KEY='$v' still wrote config.local"
done

# --- GIT_SIGNING_KEY picks another key
h=$(new_home custom-key)
ssh-keygen -q -t ed25519 -N '' -C test -f "$h/.ssh/other"
setup "$h" GIT_SIGNING_KEY="$h/.ssh/other.pub" >/dev/null
[[ "$(in_home "$h" git config --get user.signingkey)" == "$h/.ssh/other.pub" ]] &&
  ok "GIT_SIGNING_KEY selects the key" || ng "GIT_SIGNING_KEY was not used"

# --- a relative GIT_SIGNING_KEY is stored as an absolute path
h=$(new_home relative-key)
add_key "$h"
(cd "$h" && in_home "$h" env GIT_SIGNING_KEY=.ssh/id_ed25519.pub bash "$REPO/setup_git_signing.sh" >/dev/null)
[[ "$(in_home "$h" git config --get user.signingkey)" == "$h/.ssh/id_ed25519.pub" ]] &&
  ok "relative GIT_SIGNING_KEY is made absolute" || ng "relative GIT_SIGNING_KEY was stored as is"

# --- a private key path is mapped to its .pub, and allowed_signers gets the public key
h=$(new_home private-key)
add_key "$h"
setup "$h" GIT_SIGNING_KEY="$h/.ssh/id_ed25519" >/dev/null
[[ "$(in_home "$h" git config --get user.signingkey)" == "$h/.ssh/id_ed25519.pub" ]] &&
  ok "private key path is mapped to .pub" || ng "private key path was not mapped to .pub"
grep -qF "$(cut -d' ' -f1,2 "$h/.ssh/id_ed25519.pub")" "$h/.config/git/allowed_signers" &&
  ok "allowed_signers has the public key for a private key path" || ng "allowed_signers is wrong for a private key path"

# --- a file that is not a public key is refused
h=$(new_home not-a-key)
echo garbage >"$h/.ssh/junk"
setup "$h" GIT_SIGNING_KEY="$h/.ssh/junk" >/dev/null 2>&1
[[ ! -e "$h/.config/git/config.local" ]] && ok "non-key file is refused" || ng "non-key file wrote config.local"

# --- a signingkey set by hand is kept
h=$(new_home hand-set)
add_key "$h"
git config --file "$h/.config/git/config.local" user.signingkey "key::ssh-ed25519 AAAAhand"
setup "$h" >/dev/null
[[ "$(git config --file "$h/.config/git/config.local" user.signingkey)" == "key::ssh-ed25519 AAAAhand" ]] &&
  ok "existing user.signingkey is kept" || ng "existing user.signingkey was overwritten"

echo "pass=$pass fail=$fail"
[[ $fail -eq 0 ]]
