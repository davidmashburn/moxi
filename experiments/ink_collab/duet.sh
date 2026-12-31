#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# != 2 || ( $1 != replay && $1 != build ) || ! $2 || -e $2 || -L $2 ]]; then
    echo 'Usage: duet.sh build NEW_DIRECTORY | replay NEW_CAPTURE_DIRECTORY' >&2
    exit 2
fi
[[ $(uname -s) == Darwin ]] || { echo 'The Duet window uses AppKit.' >&2; exit 2; }
dest=experiments/ink_collab
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-duet.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
args=(-O1 -j 1 -I src -I "$dest" -I "${YMO_ROOT:-$PWD/../ymo}" -I experiments/scratchpad)
window=native/macos_window.m
if [[ $1 == replay ]]; then
    args+=(-D INK_REPLAY=1 -D ASSERT=all)
    window=$dest/host/tests/duet_probe.m
fi
clang -O2 -fobjc-arc -fmodules -DMOXI_SINGLE_PRESS_SHORTCUTS=1 -c "$window" -o "$work/window.o"
clang -O2 -fobjc-arc -fmodules -c native/macos_text.m -o "$work/text.o"
nice -n 15 "${MOJO:-mojo}" build "${args[@]}" -Xlinker "$work/window.o" -Xlinker "$work/text.o" \
    -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker CoreText \
    "$dest/duet_native.mojo" -o "$work/duet"
mkdir -- "$2"
if [[ $1 == build ]]; then
    cp "$work/duet" "$2/duet"
    echo "Built $2/duet. Launch it with --example for the butterfly."
else
    MOXI_LIFECYCLE_CAPTURE_DIR="$2" "$work/duet"
fi
