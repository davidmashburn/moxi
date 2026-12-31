#!/usr/bin/env bash
# Both offline writers finish before any reader sees their files.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-peers.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
"${MOJO:-mojo}" build -O1 -D ASSERT=all -I "$root/src" -I "${YMO_ROOT:-$root/../ymo}" \
    -I "$here" "$here/peers_test.mojo" -o "$work/peer"
(
    cd "$work"
    mkdir alice bob
    ./peer offline-a &
    alice=$!
    ./peer offline-b &
    bob=$!
    status=0
    wait "$alice" || status=$?
    wait "$bob" || status=$?
    if [[ $status != 0 ]]; then exit "$status"; fi
    ./peer restart-a
    ./peer restart-b
)
