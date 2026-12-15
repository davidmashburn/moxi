#!/usr/bin/env bash
# Compile instrumented copies of the AppKit painter only for timing comparisons.
set -euo pipefail
cd "$(dirname "$0")/../.."
mode=${1:?missing timing mode}
out=${2:?missing output directory}
flags=(-O3 -Wall -Wextra -Werror -fobjc-arc -fmodules -I native -I "$out")
case "$mode" in
  parts)
    patch -s -F0 -o "$out/parts.m" native/macos_window.m < native/tests/macos_draw_timing.patch
    clang "${flags[@]}" -c "$out/parts.m" -o "$out/parts.o"
    ;;
  frame)
    patch -s -F0 -o "$out/path-window.m" native/macos_window.m < native/tests/macos_frame_timing.patch
    clang "${flags[@]}" -c native/tests/macos_frame_metrics.m -o "$out/metrics.o"
    ;;
  *)
    echo "Expected parts or frame" >&2
    exit 2
    ;;
esac
