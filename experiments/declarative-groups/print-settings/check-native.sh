#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
clang -fobjc-arc -c ../../../tests/native_lifecycle_probe.m -o "$build/probe.o"
build_check() {
    pixi run --locked mojo build -I ../../../src -I .. "${@:2}" -Xlinker "$build/probe.o" \
        -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker QuartzCore "$1" -o "$build/check"
}

for style in blocks calls; do
    echo "$style"
    build_check native_check.mojo -I "$style"
    if [[ -n ${MOXI_LIFECYCLE_CAPTURE_DIR:-} ]]; then
        mkdir -p "$MOXI_LIFECYCLE_CAPTURE_DIR/$style"
        MOXI_LIFECYCLE_CAPTURE_DIR="$MOXI_LIFECYCLE_CAPTURE_DIR/$style" "$build/check"
    else
        "$build/check"
    fi
done
build_check placement_native.mojo
for style in blocks calls; do
    "$build/check" "$style"
done
