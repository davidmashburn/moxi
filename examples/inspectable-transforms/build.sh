#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if ! command -v mojo >/dev/null; then exec pixi run bash examples/inspectable-transforms/build.sh "$@"; fi
bash examples/spatial-explorer/build-core.sh
out=dist/inspectable-transforms
mkdir -p "$out"
case "${1:-}" in
  "") host=dist/spatial-explorer/window.o; replay=0; app=transforms ;;
  --replay)
    host="$out/host.o"; replay=1; app=transforms-replay
    clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/tests/macos_window_replay.m -o "$host"
    ;;
  *) echo "Usage: $0 [--replay]" >&2; exit 2 ;;
esac
link=(-Xlinker "$host")
for name in core api renderer text; do link+=(-Xlinker "dist/spatial-explorer/$name.o"); done
for framework in Cocoa CoreText Metal QuartzCore; do link+=(-Xlinker -framework -Xlinker "$framework"); done
mojo build -I src -D "MOXI_REPLAY=$replay" "${link[@]}" -Xlinker -lc++ examples/inspectable-transforms/main.mojo -o "$out/$app"
echo "Built $out/$app"
