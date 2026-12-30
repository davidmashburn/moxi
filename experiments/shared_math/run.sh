#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
ymo="${YMO_ROOT:-$PWD/../ymo}"
hb="${MOXI_HARFBUZZ_PREFIX:-/opt/homebrew/opt/harfbuzz}"
here=experiments/shared_math
if [[ ! -f "$ymo/ymo/doc.mojo" ]]; then
    echo "Set YMO_ROOT to the Ymo checkout containing ymo/doc.mojo." >&2
    exit 1
fi
mkdir -p dist
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
flags=(-O2 -Wall -Wextra -Werror -fobjc-arc -fmodules)
clang "${flags[@]}" -c native/macos_window.m -o "$work/window.o"
clang -O2 -fobjc-arc -fmodules -c native/macos_text.m -o "$work/text.o"
clang "${flags[@]}" -I "$hb/include/harfbuzz" -c native/math/font.m -o "$work/font.o"
target="$here/main.mojo"
binary=dist/shared-math
extra=(-Xlinker "$work/font.o")
if [[ ${1:-} == --replay ]]; then
    target="$here/replay.mojo"
    binary="$work/replay"
    clang "${flags[@]}" -c tests/math/native_probe.m -o "$work/probe.o"
    extra+=(-Xlinker "$work/probe.o")
fi
mojo build -O0 -I src -I "$ymo" -I "$here" "$target" \
    -Xlinker "$work/window.o" -Xlinker "$work/text.o" "${extra[@]}" \
    -Xlinker "$hb/lib/libharfbuzz.dylib" -Xlinker -framework -Xlinker Cocoa \
    -Xlinker -framework -Xlinker CoreText -o "$binary"
if [[ ${1:-} != build ]]; then
    "$binary"
fi
