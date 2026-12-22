#!/usr/bin/env bash
# Run with pixi run --locked bash tests/workbench_input.sh on macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d "${TMPDIR:-/tmp}/moxi-workbench-input.XXXXXX")
trap 'rm -rf "$build"' EXIT
clang -O1 -Wall -Wextra -Werror -fobjc-arc -c native/tests/macos_workbench_input.m -o "$build/input.o"
mojo build -I src -I examples -I examples/investigation-tools -Xlinker "$build/input.o" \
    -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker QuartzCore \
    tests/workbench/input.mojo -o "$build/replay"
cp examples/data/workbench-tail.csv "$build/📁-日本語.csv"
cd "$build"
./replay
