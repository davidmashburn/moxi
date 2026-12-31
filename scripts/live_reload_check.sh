#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/moxi-live-reload-check.XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT

clang -DMOXI_DESKTOP_DEVELOPMENT=1 -O3 -Wall -Wextra -Werror -fobjc-arc -fmodules \
  -c native/macos_window.m -o "$build_dir/macos_window.o"
mkdir -p dist
mojo build -D MOXI_DESKTOP_DEVELOPMENT=1 -I src -I examples \
  -Xlinker "$build_dir/macos_window.o" \
  -Xlinker -framework -Xlinker Cocoa \
  -Xlinker -export_dynamic \
  tests/live_reload.mojo -o dist/moxi-live-reload-check
./dist/moxi-live-reload-check
