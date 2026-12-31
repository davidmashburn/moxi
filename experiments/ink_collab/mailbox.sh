#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-mailbox.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
"${CC:-cc}" -std=c11 -c "$ymo/native/journal.c" -o "$work/journal.o"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/mailbox_test.mojo" -o "$work/trial"
cd "$work"
./trial init
for mode in both race; do
    ./trial "$mode" 1 &
    first=$!
    ./trial "$mode" 2 &
    second=$!
    status=0
    wait "$first" || status=$?
    wait "$second" || status=$?
    if [[ $status != 0 ]]; then exit "$status"; fi
done
./trial verify
echo "PASS Ink mailboxes, concurrent peers, competing writers, explicit publication, restart and route rejection"
