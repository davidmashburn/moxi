#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-save-gate.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
export TMPDIR="$work"
ulimit -c 0
mkdir "$work/fixtures"
nice -n 15 clang -O0 -fobjc-arc -fblocks -Wall -Wextra -Werror \
    -DMOXI_INK_JOURNAL_TESTING -DNS_BLOCK_ASSERTIONS \
    experiments/ink_collab/save_gate.m native/hosts/moxi_ink_quota.c \
    native/hosts/moxi_ink_journal.c -framework Foundation -framework CoreFoundation \
    -o "$work/save_gate"
"$work/save_gate" "$work/fixtures" "$@"
