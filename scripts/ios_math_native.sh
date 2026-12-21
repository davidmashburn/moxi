#!/usr/bin/env bash
# HarfBuzz libs + ios_math_font.m for the formula-editor iOS app.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"
# shellcheck source=ios_native_common.sh
source "$(dirname "$0")/ios_native_common.sh"

if [[ -z "${DERIVED_FILE_DIR:-}" ]]; then
  echo "ios_math_native.sh: DERIVED_FILE_DIR is required" >&2
  exit 2
fi

ios_native_clang_flags
out="$DERIVED_FILE_DIR"
mkdir -p "$out"

math_self="$(cd "$(dirname "$0")" && pwd)/ios_math_native.sh"
math_src="$repo_dir/native/ios/ios_math_font.m"
libs_dir="${MOXI_HARFBUZZ_LIBS_DIR:-$out}"
hb_adapter_dir="${MOXI_HARFBUZZ_ADAPTER_DIR:-$out}"

math_stamp="$out/.math_adapter.stamp"
math_linker="$out/math_linker.args"
hb_linker="$hb_adapter_dir/linker.args"

math_key=(
  "$math_self" "$math_src" "$hb_linker"
  "$MOXI_IOS_NATIVE_PLATFORM" "$MOXI_IOS_ARCH" "$MOXI_CMAKE_OSX_SYSROOT" "$MOXI_IOS_MIN_VERSION"
)

if ios_native_cache_valid "$math_stamp" "${math_key[@]}" && [[ -f "$math_linker" ]]; then
  exit 0
fi

if [[ ! -f "$hb_linker" ]]; then
  export DERIVED_FILE_DIR="$hb_adapter_dir"
  export MOXI_HARFBUZZ_LIBS_DIR="$libs_dir"
  bash scripts/ios_harfbuzz_native.sh
fi

if [[ ! -f "$hb_linker" ]]; then
  echo "ios_math_native.sh: HarfBuzz linker metadata missing at $hb_linker" >&2
  exit 1
fi

ios_native_clang "" -fobjc-arc -fmodules -O2 -Wall -Wextra -Werror \
  -I"$libs_dir/include/harfbuzz" -I"$libs_dir/include/freetype2" \
  -c "$math_src" -o "$out/ios_math_font.o"

: >"$math_linker"
{
  cat "$hb_linker"
  echo "$out/ios_math_font.o"
} >>"$math_linker"

ios_native_cache_write "$math_stamp" "${math_key[@]}"