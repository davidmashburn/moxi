#!/usr/bin/env bash
set -euo pipefail
app_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
repo="$(cd "$app_dir/../.." && pwd)"
mkdir -p "$app_dir/dist"
cc -O3 -Wall -Wextra -Werror -c "$repo/native/svg_export.c" -o "$app_dir/dist/export.o"
pixi run --manifest-path "$repo/pixi.toml" mojo build -I "$repo/src" -I "$app_dir/src" \
  -Xlinker "$app_dir/dist/export.o" "$app_dir/tests/test_export.mojo" -o "$app_dir/dist/test-export"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/moxi-fdg-export.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
if command -v "${MOXI_FDG_RSVG-rsvg-convert}" >/dev/null 2>&1; then
    "$app_dir/dist/test-export" "$scratch" --converted
else
    echo "Skipping PNG and PDF snapshots because rsvg-convert is unavailable"
    "$app_dir/dist/test-export" "$scratch"
fi
