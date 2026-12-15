#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if ! command -v mojo >/dev/null; then exec pixi run bash examples/spatial-world-panel/build.sh "$@"; fi
bash examples/spatial-explorer/build-core.sh
mkdir -p dist/spatial-world-panel
link=(-Xlinker dist/spatial-explorer/libmoxi_spatial.a -Xlinker dist/spatial-explorer/text.o)
for framework in Cocoa CoreText Metal QuartzCore; do link+=(-Xlinker -framework -Xlinker "$framework"); done
mojo build -D MOXI_REPLAY=0 -I src "${link[@]}" -Xlinker dist/spatial-explorer/window.o -Xlinker -lc++ examples/spatial-world-panel/main.mojo -o dist/spatial-world-panel/panel
if [[ ${1:-} == --replay ]]; then
  clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/tests/macos_text_projection_replay.m -o dist/spatial-world-panel/host.o
  mojo build -D MOXI_REPLAY=1 -I src "${link[@]}" -Xlinker dist/spatial-world-panel/host.o -Xlinker -lc++ examples/spatial-world-panel/main.mojo -o dist/spatial-world-panel/panel-replay
fi
