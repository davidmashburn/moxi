#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
trial="$PWD/experiments/declarative-groups/live-toolbar"
export PYTHONPATH="$trial${PYTHONPATH:+:$PYTHONPATH}"
mkdir -p "$trial/dist"
evidence="${1:-$trial/dist/native-evidence}"
mkdir -p "$evidence"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/tests/macos_window_replay.m -o "$trial/dist/macos_window.o"
pixi run --locked mojo build -I src -I "$trial" -Xlinker "$trial/dist/macos_window.o" -Xlinker -framework -Xlinker Cocoa "$trial/native_check.mojo" -o "$trial/dist/native-check"
"$trial/dist/native-check" "$scratch/toolbar.calls" "$evidence"
