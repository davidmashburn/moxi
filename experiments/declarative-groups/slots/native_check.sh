#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build=$(mktemp -d "${TMPDIR:-/tmp}/moxi-slots.XXXXXX")
trap 'rm -rf "$build"' EXIT
python3 -B compile_card.py examples/custom.calls "$build/surface.mojo"
clang -fobjc-arc -c ../../../tests/native_lifecycle_probe.m -o "$build/probe.o"
pixi run --locked mojo build -I ../../../src -I "$build" -Xlinker "$build/probe.o" \
    -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker QuartzCore native_check.mojo -o "$build/check"
"$build/check"
