#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../.."
nice -n 15 "${MOJO:-mojo}" run -j 1 -O1 -D ASSERT=all -I src -I "${YMO_ROOT:-$PWD/../ymo}" \
    -I "$here" "$here/picking_test.mojo"
