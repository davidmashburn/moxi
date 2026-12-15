#!/usr/bin/env bash
set -euo pipefail
output=${1:+$(mkdir -p "$1" && cd "$1" && pwd)}
cd "$(dirname "$0")"
build=$(mktemp -d "${TMPDIR:-/tmp}/moxi-review.XXXXXX")
trap 'rm -rf "$build"' EXIT
clang -O1 -Wall -Wextra -Werror -fobjc-arc -c ../../../../native/tests/macos_field_editor_probe.m -o "$build/probe.o"
for style in plain slots; do
    echo "$style"
    surfaces=(-I "$style")
    if [[ "$style" == plain ]]; then
        surfaces+=(-I ../drawer/typed)
    fi
    pixi run --locked mojo build -I ../../../../src -I ../.. -I .. -I ../drawer \
        "${surfaces[@]}" -Xlinker "$build/probe.o" -Xlinker -framework -Xlinker Cocoa \
        -Xlinker -framework -Xlinker QuartzCore review_native.mojo -o "$build/check"
    if [[ -n "$output" ]]; then
        mkdir -p "$output/$style"
        "$build/check" "$output/$style"
    else
        "$build/check"
    fi
done
