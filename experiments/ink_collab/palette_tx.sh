#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-palette.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" \
    -I "${YMO_ROOT:-$root/../ymo}" -I "$here" "$here/palette_tx.mojo" -o "$work/trial"
"$work/trial"
