#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=dist/spatial-probe
mkdir -p "$out"
candidate=${1:-comparison}
if [[ $# -gt 2 || ( $# -eq 2 && $2 != --replay ) ]]; then
  echo 'Usage: build.sh [comparison|bridge] [--replay]' >&2
  exit 2
fi
frameworks=(-framework Cocoa -framework CoreText -framework Metal -framework QuartzCore)
case "$candidate" in
  comparison) define=-DSP_SCENEKIT=1; frameworks+=(-framework SceneKit) ;;
  bridge) define=-DSP_SCENEKIT=0 ;;
  *) echo 'Usage: build.sh [comparison|bridge] [--replay]' >&2; exit 2 ;;
esac
cflags=(-O2 -Wall -Wextra -Werror)
objc=(-fobjc-arc -fmodules -Wno-deprecated-declarations)
clang "${cflags[@]}" "${objc[@]}" "$define" -c native/spatial/mesh_host.m -o "$out/$candidate-mesh.o"
clang "${cflags[@]}" "${objc[@]}" -c native/macos_window.m -o "$out/$candidate-window.o"
clang++ -std=c++20 "${cflags[@]}" "$define" experiments/spatial-probe/probe.cpp \
  "$out/$candidate-mesh.o" "$out/$candidate-window.o" "${frameworks[@]}" -o "$out/$candidate"
if [[ "${2:-}" == --replay ]]; then
  clang "${cflags[@]}" "${objc[@]}" -c native/tests/macos_window_replay.m -o "$out/$candidate-replay-window.o"
  clang++ -std=c++20 "${cflags[@]}" "$define" -DSP_REPLAY=1 experiments/spatial-probe/probe.cpp \
    "$out/$candidate-mesh.o" "$out/$candidate-replay-window.o" "${frameworks[@]}" -o "$out/$candidate-replay"
  clang++ -std=c++20 "${cflags[@]}" -dynamiclib experiments/spatial-probe/fixture.cpp \
    "$out/$candidate-mesh.o" "$out/$candidate-window.o" "${frameworks[@]}" -o "$out/$candidate-benchmark.dylib"
fi
