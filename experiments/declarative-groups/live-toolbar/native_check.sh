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
clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/macos_window.m -o "$trial/dist/macos_window.o"
clang -Wall -Wextra -Werror -fobjc-arc -fmodules -c "$trial/native_probe.m" -o "$trial/dist/native_probe.o"
pixi run --locked mojo build -I src -I "$trial" -Xlinker "$trial/dist/macos_window.o" -Xlinker "$trial/dist/native_probe.o" -Xlinker -framework -Xlinker Cocoa "$trial/native_check.mojo" -o "$trial/dist/native-check"
"$trial/dist/native-check" "$scratch/toolbar.calls" "$evidence"
