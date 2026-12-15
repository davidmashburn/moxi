#!/usr/bin/env bash
set -euo pipefail
output=${1:+$(mkdir -p "$1" && cd "$1" && pwd)}
cd "$(dirname "$0")"
build=$(mktemp -d "${TMPDIR:-/tmp}/moxi-drawer.XXXXXX")
trap 'rm -rf "$build"' EXIT
clang -O1 -Wall -Wextra -Werror -fobjc-arc -c ../../../../native/tests/macos_field_editor_probe.m -o "$build/probe.o"
for style in direct typed helper; do
    echo "$style"
    pixi run --locked mojo build -I ../../../../src -I ../.. -I .. -I "$style" \
        -Xlinker "$build/probe.o" -Xlinker -framework -Xlinker Cocoa \
        -Xlinker -framework -Xlinker QuartzCore drawer_native.mojo -o "$build/check"
    if [[ -n "$output" ]]; then
        mkdir -p "$output/$style"
        "$build/check" "$output/$style"
    else
        "$build/check"
    fi
done
