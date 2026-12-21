#!/usr/bin/env bash
# Offscreen Metal bridge for the metal-scene iOS / Mac Catalyst app.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"
# shellcheck source=ios_native_common.sh
source "$(dirname "$0")/ios_native_common.sh"

if [[ -z "${DERIVED_FILE_DIR:-}" ]]; then
  echo "ios_metal_native.sh: DERIVED_FILE_DIR is required" >&2
  exit 2
fi

ios_native_clang_flags
out="$DERIVED_FILE_DIR"
mkdir -p "$out"

metal_self="$(cd "$(dirname "$0")" && pwd)/ios_metal_native.sh"
metal_src="$repo_dir/native/macos_metal.m"
stamp="$out/.metal_adapter.stamp"
linker_args="$out/metal_linker.args"

cache_key=(
  "$metal_self" "$metal_src"
  "$MOXI_IOS_NATIVE_PLATFORM" "$MOXI_IOS_ARCH" "$MOXI_CMAKE_OSX_SYSROOT" "$MOXI_IOS_MIN_VERSION"
)

if ios_native_cache_valid "$stamp" "${cache_key[@]}" && [[ -f "$linker_args" ]]; then
  exit 0
fi

ios_native_clang "" -fobjc-arc -fmodules -O2 -Wall -Wextra -Werror \
  -c "$metal_src" -o "$out/macos_metal_ios.o"

{
  echo "$out/macos_metal_ios.o"
  echo -framework
  echo Metal
  echo -framework
  echo QuartzCore
  echo -framework
  echo CoreText
  echo -framework
  echo CoreGraphics
  echo -framework
  echo Foundation
} >"$linker_args"

ios_native_cache_write "$stamp" "${cache_key[@]}"