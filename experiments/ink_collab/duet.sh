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
window=$dest/host/macos_duet.m
objc=(-DMOXI_SINGLE_PRESS_SHORTCUTS=1)
if [[ $1 == replay ]]; then
    args+=(-D INK_REPLAY=1 -D ASSERT=all)
    objc+=(-DINK_REPLAY=1)
fi
clang -O2 -fobjc-arc -fmodules "${objc[@]}" -c "$window" -o "$work/window.o"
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
    python3 - "$2" <<'PY'
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

root = Path(sys.argv[1])
teal, violet, coral = "rgb(8,127,129)", "rgb(128,84,205)", "rgb(237,98,88)"
base = [teal, violet]
expected = {
    "save-0-A.ink.svg": base,
    "save-1-B.ink.svg": base + [violet, coral],
    "save-2-A.ink.svg": base + [violet],
    "save-3-B.ink.svg": base + [coral],
}
ns = "{http://www.w3.org/2000/svg}"
if set(p.name for p in root.glob("*.svg")) != set(expected):
    raise SystemExit("Unexpected set of saved pages")
for name, colors in expected.items():
    doc = ET.parse(root / name).getroot()
    marks = [p.get("stroke") or p.get("fill") for p in doc.iter(ns + "path")]
    meta = doc.find(ns + "metadata")
    if (marks != colors or meta is None or meta.get("id") != "moxi-drawing-v1"
            or not meta.text or doc.get("viewBox") != "0 0 400.0 400.0"):
        raise SystemExit(f"{name} has unexpected marks or editable data: {marks}")
print("PASS four editable saves during review, after approval, after Undo and while paused")
PY
    nice -n 15 "${MOJO:-mojo}" build "${args[@]}" "$dest/duet_reopen.mojo" -o "$work/reopen"
    "$work/reopen" "$2" "$work/edited.ink.svg"
fi
