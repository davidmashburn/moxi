#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-live-crash.XXXXXXXX")
work=$(cd "$work" && pwd)
peer=
cleanup() {
    if [[ -n $peer ]]; then wait "$peer" || true; fi
    rm -rf -- "$work"
}
trap cleanup EXIT
unset INK_TEST_CRASH YMO_CRASH
"${CC:-cc}" -std=c11 -I "$ymo/native" -c "$here/live_crash.c" -o "$work/journal.o"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/live_crash.mojo" -o "$work/trial"
fixture="$root/examples/vector_editor/fixtures/moth.svg"
for point in before after; do
    mkdir "$work/$point"
    cd "$work/$point"
    "$work/trial" peer "$point" "$fixture" &
    peer=$!
    status=0
    INK_TEST_CRASH="$point" "$work/trial" writer "$point" "$fixture" || status=$?
    if [[ $status != 77 ]]; then
        echo "Expected $point-COMMIT exit 77, saw $status" >&2
        exit 1
    fi
    mkdir exited
    "$work/trial" reopen "$point" "$fixture"
    wait "$peer"
    peer=
    echo "PASS $point sender COMMIT, exit $status, paused restart, re-share, paint and undo"
done
