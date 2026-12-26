#!/usr/bin/env bash
set -euo pipefail

script_dir=$(CDPATH="" cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/lib.sh"
exec_htask watch uninstall "$@"
