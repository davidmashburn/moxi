#!/usr/bin/env bash
set -euo pipefail
app_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
moxi_source="${MOXI_SOURCE_DIR:-$app_dir/../..}"
moxi_dir="$(cd "$moxi_source" && pwd)"
if ! command -v mojo >/dev/null; then
  exec pixi run --locked --manifest-path "${MOXI_PIXI_MANIFEST:-$moxi_dir/pixi.toml}" bash "$app_dir/scripts/check-native-frame.sh" "$@"
fi
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/moxi-fdg-frame.XXXXXX")"
trap 'rm -rf "$work_dir"' EXIT
clang -O3 -Wall -Wextra -Werror -fobjc-arc -fmodules -I "$moxi_dir/native" \
  -c "$moxi_dir/native/tests/macos_frame_probe.m" -o "$work_dir/host.o"
clang -O3 -Wall -Wextra -Werror -fobjc-arc -fmodules \
  -c "$moxi_dir/native/macos_services.m" -o "$work_dir/save.o"
clang -O3 -Wall -Wextra -Werror -c "$moxi_dir/native/svg_export.c" -o "$work_dir/export.o"
mojo build \
  -I "$moxi_dir/src" -I "$app_dir/src" "$app_dir/../../tests/fdg/test_native_frame.mojo" \
  -Xlinker "$work_dir/export.o" -Xlinker "$work_dir/host.o" -Xlinker "$work_dir/save.o" \
  -Xlinker -framework -Xlinker Cocoa \
  -Xlinker -framework -Xlinker UniformTypeIdentifiers \
  -o "$work_dir/test-frame"
"$work_dir/test-frame"
