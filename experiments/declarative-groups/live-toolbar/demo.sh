#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
trial="$PWD/experiments/declarative-groups/live-toolbar"
export PYTHONPATH="$trial${PYTHONPATH:+:$PYTHONPATH}"
mkdir -p "$trial/dist"
clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/macos_window.m -o "$trial/dist/macos_window.o"
pixi run --locked mojo build -I src -I "$trial" -Xlinker "$trial/dist/macos_window.o" -Xlinker -framework -Xlinker Cocoa "$trial/demo.mojo" -o "$trial/dist/live-toolbar"
exec "$trial/dist/live-toolbar" "${1:-$trial/toolbar.calls}"
