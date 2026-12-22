#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if ! command -v mojo >/dev/null; then exec pixi run bash examples/spatial-explorer/build-core.sh "$@"; fi
mkdir -p dist/spatial-explorer
cflags=(-O2 -Wall -Wextra -Werror)
clang++ -std=c++20 "${cflags[@]}" -c native/spatial/core.cpp -o dist/spatial-explorer/core.o
clang++ -std=c++20 "${cflags[@]}" -c native/spatial/api.cpp -o dist/spatial-explorer/api.o
clang "${cflags[@]}" -fobjc-arc -fmodules -c native/spatial/renderer.m -o dist/spatial-explorer/renderer.o
clang "${cflags[@]}" -fobjc-arc -fmodules -c native/macos_text.m -o dist/spatial-explorer/text.o
clang "${cflags[@]}" -fobjc-arc -fmodules -c native/macos_window.m -o dist/spatial-explorer/window.o
ar rcs dist/spatial-explorer/libmoxi_spatial.a dist/spatial-explorer/core.o dist/spatial-explorer/api.o dist/spatial-explorer/renderer.o
mojo precompile -I src src/moxi_spatial -o dist/spatial-explorer/moxi_spatial.mojoc
