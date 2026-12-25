#!/usr/bin/env bash
set -euo pipefail

HOOK="$(cd "$(dirname "$0")" && pwd)/pre-commit"
ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
ROOT=$(cd "$ROOT" && pwd -P)
export HOME="$ROOT" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_CONFIG_COUNT
export DOTFILES_DENY_PATTERNS="$ROOT/fixture-rules"
fails=0

setup() {
  work=$(mktemp -d "$ROOT/repo.XXXXXXXX")
  cd "$work"
  git init -q
  git config user.email fixture
  git config user.name fixture
  git config core.hooksPath .githooks
  mkdir .githooks
  cp "$HOOK" .githooks/pre-commit
  printf '%s\n' '# ignored' '' 'marker-[0-9]+' > "$DOTFILES_DENY_PATTERNS"
}

stage() {
  printf '%s\n' "$1" > "${2:-fixture-file}"
  git add -- "${2:-fixture-file}"
}

check_commit() {
  local result=pass
  git commit -qm test > "$ROOT/output" 2>&1 || result=block
  if [[ $result != "$1" ]] ||
     { [[ $result == block ]] && ! grep -q '^pre-commit:' "$ROOT/output"; } ||
     grep -Eiq 'fixture|marker|payload|@|/' "$ROOT/output"; then
    echo "FAIL - $2"
    fails=$((fails + 1))
  else
    echo "ok   - $2"
  fi
}

setup
stage 'ignored marker-x'
check_commit pass 'comments, blank rules and near misses'
stage 'payload MARKER-42'
check_commit block 'case-insensitive expression'
stage '++ marker-42'
check_commit block 'content resembling a header'
stage $'++ x\nmarker-42'
check_commit block 'line after apparent header'
printf 'clean\n' > fixture-file
check_commit block 'unstaged cleanup cannot mask staged content'
git add fixture-file
echo marker-42 >> fixture-file
check_commit pass 'unstaged match'
git add fixture-file
git commit -qm seed --no-verify
stage clean
check_commit pass 'remove matching line'

for path in 'fixture-"quote' 'fixture-文字' $'fixture-\nfile'; do
  setup
  git config core.quotePath true
  stage marker-42 "$path"
  check_commit block 'quoted path'
done

for setting in diff.mnemonicPrefix diff.noprefix; do
  setup
  git config "$setting" true
  stage marker-42
  check_commit block "$setting"
done

setup
ln -s target fixture-file
git add fixture-file
git commit -qm seed
unlink fixture-file
stage marker-42
check_commit block 'type change'

setup
stage clean marker-42
check_commit block 'new path'
setup
stage clean
git commit -qm seed
git mv fixture-file marker-42
check_commit block 'rename destination'
git mv marker-42 safe
check_commit pass 'safe rename'

setup
printf '  # ignored\r\n\r\nmarker-[0-9]+$\r\n' > "$DOTFILES_DENY_PATTERNS"
stage clean
check_commit pass 'CRLF rules allow clean changes'
stage marker-42
check_commit block 'CRLF rules preserve end anchors'

for rules in '' $'  # ignored\n  ' 'marker-('; do
  setup
  printf '%s\n' "$rules" > "$DOTFILES_DENY_PATTERNS"
  stage clean
  check_commit block 'empty or invalid rules'
done
setup
stage clean
printf 'marker\0broken\n' > "$DOTFILES_DENY_PATTERNS"
check_commit block 'binary rules'
printf 'marker\n' > "$DOTFILES_DENY_PATTERNS"
mv "$DOTFILES_DENY_PATTERNS" "$ROOT/backup"
check_commit block 'missing rules'
mkdir "$DOTFILES_DENY_PATTERNS"
check_commit block 'non-file rules'
rmdir "$DOTFILES_DENY_PATTERNS"
mv "$ROOT/backup" "$DOTFILES_DENY_PATTERNS"
chmod 000 "$DOTFILES_DENY_PATTERNS"
if [[ ! -r $DOTFILES_DENY_PATTERNS ]]; then
  check_commit block 'unreadable rules'
fi
chmod 600 "$DOTFILES_DENY_PATTERNS"

setup
stage "password = \${INPUT}"
check_commit pass 'variable reference'
value=payload123456
stage "password = \"$value\""
check_commit block 'literal credential'
kind=RSA
stage "-----BEGIN $kind PRIVATE KEY-----"
check_commit block 'private key header'
stage clean
stage clean .env.sample
check_commit pass 'sample file'
stage clean .env
check_commit block 'local environment file'

setup
stage 'name@variable'
check_commit pass 'incomplete address'
stage "use \$HOME/config and ~/config"
check_commit pass 'portable paths'
address=$(printf 'fixture@%s.%s' 'x' 'zz')
stage "contact <$address>"
check_commit block 'email in content'
setup
stage clean "$address"
check_commit block 'email in path'
for base in home Users; do
  setup
  stage "root=/${base}/fixture/config"
  check_commit block 'absolute home path'
done

setup
base=Users
stage "C:\\$base\\fixture\\config"
check_commit block 'absolute home path with backslashes'

setup
git config diff.fixture.textconv false
stage 'fixture-file diff=fixture' .gitattributes
git config diff.external false
git config color.diff always
git config diff.algorithm histogram
git config diff.context 8
git config diff.interHunkContext 8
git config diff.relative true
stage clean
check_commit pass 'custom diff settings'
stage marker-42
check_commit block 'custom diff settings with match'
git config diff.orderFile "$ROOT/fixture-missing"
stage safe
check_commit block 'failed diff with sensitive diagnostic'

setup
printf 'a\0b' > fixture-file
git add fixture-file
check_commit block 'binary addition'
git commit -qm seed --no-verify
git config diff.renames false
git mv fixture-file safe
check_commit pass 'unchanged binary rename'
git rm -q safe
check_commit pass 'binary deletion'

setup
git add .githooks/pre-commit
git commit -qm seed
git worktree add -q --detach "$ROOT/linked"
cd "$ROOT/linked"
unset DOTFILES_DENY_PATTERNS
mkdir -p "$HOME/.config/git"
printf 'marker-[0-9]+\n' > "$HOME/.config/git/dotfiles-deny-patterns"
stage marker-42
check_commit block 'linked worktree with default rules'
stage clean
check_commit pass 'linked worktree with clean content'

echo payload > "$ROOT/output"
if GIT_INDEX_FILE="$ROOT/output" "$HOOK" > "$ROOT/log" 2>&1 ||
   ! grep -Fxq "pre-commit: Could not inspect staged changes." "$ROOT/log" ||
   grep -Eq "fixture|payload|/" "$ROOT/log"; then
  echo 'FAIL - failed inspection'
  fails=$((fails + 1))
fi

if ((fails)); then echo "$fails test(s) failed"; exit 1; fi
echo 'all tests passed'
