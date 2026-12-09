#!/usr/bin/env bash
# Turns on SSH commit signing for this machine by writing ~/.config/git/config.local, which the
# shared .config/git/config includes. The shared config can't set the key itself: with
# gpg.format=ssh and commit.gpgsign=true but no user.signingkey, every commit fails, so a machine
# without a key must simply not get this file.
#
# GIT_SIGNING_KEY: public key to sign with (default ~/.ssh/id_ed25519.pub). Set it to "none" or
# to an empty string to leave signing off.
# A user.signingkey already in config.local (another key, an agent-held key::...) is kept.
set -eu

key="${GIT_SIGNING_KEY-$HOME/.ssh/id_ed25519.pub}"
dir="$HOME/.config/git"
local_config="$dir/config.local"
signers="$dir/allowed_signers"

if [[ -z "$key" || "$key" == "none" ]]; then
  echo "git signing: disabled by GIT_SIGNING_KEY"
  exit 0
fi

if existing=$(git config --file "$local_config" --get user.signingkey 2> /dev/null); then
  echo "git signing: user.signingkey already set in $local_config, leaving it"
  # A key file deleted after setup makes every commit fail, and this early exit would hide it.
  if [[ "$existing" != key::* && ! -f "${existing/#\~/$HOME}" ]]; then
    echo "git signing: warning: $existing does not exist, commits will fail until it is fixed" >&2
  fi
  exit 0
fi

# git hands user.signingkey to ssh-keygen as is, so a relative path would only work from one directory.
[[ "$key" == /* ]] || key="$PWD/$key"
# Accept the private key path too; allowed_signers needs the public half.
[[ "$key" == *.pub || ! -f "$key.pub" ]] || key="$key.pub"

if [[ ! -f "$key" ]]; then
  echo "git signing: $key not found, commits stay unsigned"
  exit 0
fi

read -r key_type key_blob _ < "$key" || true
if [[ "${key_type-}" != ssh-* && "${key_type-}" != ecdsa-* && "${key_type-}" != sk-* ]] || [[ -z "${key_blob-}" ]]; then
  echo "git signing: $key is not an SSH public key, skipping" >&2
  exit 0
fi

email=$(git config --global --get user.email || true)
if [[ -z "$email" ]]; then
  echo "git signing: user.email is not set, skipping" >&2
  exit 0
fi

mkdir -p "$dir"
# allowed_signers lets `git log --show-signature` verify our own commits locally.
entry="$email namespaces=\"git\" $key_type $key_blob"
grep -qxF "$entry" "$signers" 2> /dev/null || echo "$entry" >> "$signers"

git config --file "$local_config" commit.gpgsign true
git config --file "$local_config" gpg.ssh.allowedSignersFile "$signers"
# Written last: it is what marks setup as done, so a run that dies before here is retried.
git config --file "$local_config" user.signingkey "$key"
echo "git signing: commits are signed with $key"
