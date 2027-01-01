#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-catchup-ymo.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
nice -n 19 "${MOJO:-mojo}" build -O1 -j 1 -D ASSERT=all -I src -I "${YMO_ROOT:-../ymo}" \
    -I experiments/ink_collab experiments/ink_collab/catchup_ymo.mojo -o "$work/check"
nice -n 19 "$work/check"
