#!/usr/bin/env bash
# Optional single-stream trial. Requires a C compiler and SQLite development files.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-recovery.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
"${CC:-cc}" -std=c11 -DYMO_FAULT_TEST -c "$ymo/native/journal.c" -o "$work/journal.o"
"${MOJO:-mojo}" build -O1 -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/recovery.mojo" -o "$work/trial"
for point in before after; do
    db="$work/$point.db"
    status=0
    YMO_CRASH=$point "$work/trial" "$db" write || status=$?
    if [[ $status != 77 ]]; then
        echo "Expected injected $point-COMMIT exit 77, saw $status" >&2
        exit 1
    fi
    YMO_CRASH= "$work/trial" "$db" "$point"
done
