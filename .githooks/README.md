# Pre-commit checks

The installer sets `core.hooksPath` to `.githooks` in this repository.
Keep `~/.config/git/dotfiles-deny-patterns` outside version control.
Use one case-insensitive extended regular expression per line.
Blank lines and lines whose first non-space character is `#` are ignored.
`DOTFILES_DENY_PATTERNS` overrides the file location.

The hook requires at least one valid rule and rejects invalid rules or failed checks.
It scans staged destination paths and added lines. Built-in checks flag email
addresses, absolute home paths, selected credential filenames, private key
headers and quoted credential assignments.
Git binary patches are rejected. Deletions and unchanged binary renames remain
possible when the destination passes the path checks.

Run `bash .githooks/pre-commit_test.sh` to test with temporary repositories.
