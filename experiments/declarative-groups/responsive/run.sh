#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
output=${MOXI_RESPONSIVE_BINARY:-/tmp/moxi-responsive-workspace}
if [[ ! -f native/macos_window.o ]]; then
    pixi run --locked native-object
fi
pixi run --locked mojo build -I src -I experiments/declarative-groups/responsive -Xlinker native/macos_window.o -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker QuartzCore experiments/declarative-groups/responsive/window.mojo -o "$output"
if [[ ${1:-} != --build-only ]]; then
    exec "$output"
fi
