#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-live.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
"${CC:-cc}" -std=c11 -c "$ymo/native/journal.c" -o "$work/journal.o"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/live_test.mojo" -o "$work/trial"
cd "$work"
fixture="$root/examples/vector_editor/fixtures/moth.svg"
./trial seed "$fixture"
./trial reopen "$fixture"
echo "PASS Ink Live private review, queued approval, concurrent paint, bound recovery, paused restart and writer refusal"
