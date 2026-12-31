#!/usr/bin/env bash
# Local trial only. Everything except the trusted moth fixture is disposable.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-room-limit.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
"${CC:-cc}" -std=c11 -c "$ymo/native/journal.c" -o "$work/journal.o"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/room_limit_test.mojo" -o "$work/trial"
cd "$work"
env -u YMO_CRASH -u INK_TEST_CRASH ./trial "$root/examples/vector_editor/fixtures/moth.svg"
du -sk .
