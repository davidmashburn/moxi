#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if ! command -v mojo >/dev/null; then exec pixi run bash examples/spatial-explorer/build.sh "$@"; fi
bash examples/spatial-explorer/build-core.sh
link=()
for name in core api renderer text; do link+=(-Xlinker "dist/spatial-explorer/$name.o"); done
for framework in Cocoa CoreText Metal QuartzCore; do link+=(-Xlinker -framework -Xlinker "$framework"); done
mojo build -D MOXI_REPLAY=0 -I src "${link[@]}" -Xlinker dist/spatial-explorer/window.o -Xlinker -lc++ examples/spatial-explorer/main.mojo -o dist/spatial-explorer/explorer
mkdir -p dist/MoxiSpatial.app/Contents/MacOS
cp dist/spatial-explorer/explorer dist/MoxiSpatial.app/Contents/MacOS/MoxiSpatial
if [[ ${1:-} == --replay ]]; then
  clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/tests/macos_window_replay.m -o dist/spatial-explorer/host.o
  mojo build -D MOXI_REPLAY=1 -I src "${link[@]}" -Xlinker dist/spatial-explorer/host.o -Xlinker -lc++ examples/spatial-explorer/main.mojo -o dist/spatial-explorer/explorer-replay
fi
cat > dist/MoxiSpatial.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleExecutable</key><string>MoxiSpatial</string><key>CFBundleIdentifier</key><string>org.moxi.spatial.experiment</string><key>CFBundleName</key><string>MoxiSpatial</string><key>CFBundlePackageType</key><string>APPL</string><key>NSHighResolutionCapable</key><true/></dict></plist>
PLIST
printf 'Built dist/spatial-explorer/explorer and dist/MoxiSpatial.app\n'
