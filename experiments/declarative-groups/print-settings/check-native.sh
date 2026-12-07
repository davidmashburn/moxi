#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
clang -fobjc-arc -c ../../../tests/native_lifecycle_probe.m -o "$build/probe.o"
for style in blocks calls; do
    echo "$style"
    pixi run --locked mojo build -I ../../../src -I .. -I "$style" -Xlinker "$build/probe.o" \
        -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker QuartzCore native_check.mojo -o "$build/check"
    if [[ -n ${MOXI_LIFECYCLE_CAPTURE_DIR:-} ]]; then
        mkdir -p "$MOXI_LIFECYCLE_CAPTURE_DIR/$style"
        MOXI_LIFECYCLE_CAPTURE_DIR="$MOXI_LIFECYCLE_CAPTURE_DIR/$style" "$build/check"
    else
        "$build/check"
    fi
done
