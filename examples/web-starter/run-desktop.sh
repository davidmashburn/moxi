#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cd "$here/../.."
pixi run native-object
mkdir -p "$here/dist"
pixi run bash scripts/build_native_demo.sh "$here/window.mojo" -I src \
    -Xlinker native/macos_window.o -Xlinker -framework -Xlinker Cocoa -o "$here/dist/window"
exec "$here/dist/window"
