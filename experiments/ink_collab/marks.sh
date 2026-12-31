#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-marks.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I src \
    -I "${YMO_ROOT:-../ymo}" -I experiments/ink_collab \
    experiments/ink_collab/marks_test.mojo -o "$work/marks"
nice -n 15 "$work/marks"
