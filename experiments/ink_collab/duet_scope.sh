#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
here=experiments/ink_collab
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-duet-scope.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
nice -n 18 "${MOJO:-mojo}" build -O1 -j 1 -D ASSERT=all -I src -I "$here" \
    -I "${YMO_ROOT:-../ymo}" "$here/duet_scope.mojo" -o "$work/check"
nice -n 18 "$work/check"
