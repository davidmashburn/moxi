#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
dest=dist/lived-spaces
mkdir -p "$dest"
if [[ "${1:-}" == "--check-model" && "$#" == 1 ]]; then
  clang++ -std=c++20 -Wall -Wextra -Werror -O2 examples/lived-spaces/preview_check.cpp native/spatial/core.cpp -o "$dest/preview-check"
  exec "$dest/preview-check"
fi
host=native/macos_window.m
flags=()
binary=exhibition
case "${1:-}" in
  --check|--check-performance)
    host=native/tests/macos_window_replay.m
    flags+=(-DMOXI_REPLAY=1)
    binary=exhibition-replay ;;
  --build-only|"") ;;
  *) echo "usage: $0 [--check-model|--build-only|--check DIR|--check-performance DIR]" >&2; exit 2 ;;
esac
clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c "$host" -o "$dest/$binary-host.o"
flags+=(-std=c++20 -Wall -Wextra -Werror -O2)
clang++ "${flags[@]}" examples/lived-spaces/window.cpp native/spatial/core.cpp "$dest/$binary-host.o" \
  -framework Cocoa -framework QuartzCore -o "$dest/$binary"
if [[ "${1:-}" != --build-only ]]; then exec "$dest/$binary" "$@"; fi
