#!/usr/bin/env bash
# Fault injection is linked into this test executable only.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-persistence.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
"${CC:-cc}" -std=c11 -DYMO_FAULT_TEST -c "$ymo/native/journal.c" -o "$work/journal.o"
"${MOJO:-mojo}" build -O1 -D ASSERT=all -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/persistence_test.mojo" -o "$work/trial"
cd "$work"
unset YMO_CRASH
printf 'unrelated' > other
./trial other refuse
test "$(cat other)" = unrelated
mkdir existing
./trial existing refuse
test ! -e existing/ink.db
for point in before after; do
    ./trial "$point" seed
    status=0
    YMO_CRASH=$point ./trial "$point" merge || status=$?
    if [[ $status != 77 ]]; then
        echo "Expected $point-COMMIT exit 77, saw $status" >&2
        exit 1
    fi
    if [[ $point == before ]]; then
        ./trial "$point" offline
        ./trial "$point" merge
    fi
    ./trial "$point" connected
done
cp before/ink.db after/ink.db
./trial after refuse
echo "PASS Ink sessions: offline and connected reopen, stale writers, conflicts, approval reset, unrelated paths, both commit faults"
