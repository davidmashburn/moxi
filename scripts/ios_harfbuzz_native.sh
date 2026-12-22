#!/usr/bin/env bash
# Build HarfBuzz + FreeType static archives and the Moxi collection adapter (no Fontconfig).
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"
# shellcheck source=ios_native_common.sh
source "$(dirname "$0")/ios_native_common.sh"

if [[ -z "${DERIVED_FILE_DIR:-}" ]]; then
  echo "ios_harfbuzz_native.sh: DERIVED_FILE_DIR is required" >&2
  exit 2
fi

ios_native_clang_flags
libs_dir="${MOXI_HARFBUZZ_LIBS_DIR:-$DERIVED_FILE_DIR}"
adapter_out="$DERIVED_FILE_DIR"
mkdir -p "$libs_dir" "$adapter_out"

harfbuzz_ver=8.5.0
freetype_ver=2.13.3
harfbuzz_sha256=77e4f7f98f3d86bf8788b53e6832fb96279956e1c3961988ea3d4b7ca41ddc27
freetype_sha256=0550350666d427c74daeb85d5ac7bb353acba5f76956395995311a9c6f063289

hb_self="$(cd "$(dirname "$0")" && pwd)/ios_harfbuzz_native.sh"
collection_src="$repo_dir/native/harfbuzz_collection.cpp"
libs_stamp="$libs_dir/.harfbuzz_libs.stamp"
adapter_stamp="$adapter_out/.harfbuzz_adapter.stamp"
linker_args="$adapter_out/linker.args"

libs_key=(
  "$hb_self" "$collection_src"
  "harfbuzz-$harfbuzz_ver" "freetype-$freetype_ver"
  "$harfbuzz_sha256" "$freetype_sha256"
  "$MOXI_IOS_NATIVE_PLATFORM" "$MOXI_IOS_ARCH" "$MOXI_CMAKE_OSX_SYSROOT" "$MOXI_IOS_MIN_VERSION"
)

adapter_key=(
  "$hb_self" "$collection_src"
  "$MOXI_IOS_NATIVE_PLATFORM" "$MOXI_IOS_ARCH" "$MOXI_CMAKE_OSX_SYSROOT" "$MOXI_IOS_MIN_VERSION"
  "$libs_stamp"
)

if ios_native_cache_valid "$libs_stamp" "${libs_key[@]}" \
  && ios_native_cache_valid "$adapter_stamp" "${adapter_key[@]}" \
  && [[ -f "$linker_args" ]] \
  && [[ -f "$libs_dir/lib/libharfbuzz.a" ]] \
  && [[ -f "$libs_dir/lib/libfreetype.a" ]]; then
  exit 0
fi

if ! ios_native_cache_valid "$libs_stamp" "${libs_key[@]}" \
  || [[ ! -f "$libs_dir/lib/libharfbuzz.a" ]]; then
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT

  hb_archive="$work/harfbuzz-${harfbuzz_ver}.tar.xz"
  ft_archive="$work/freetype-${freetype_ver}.tar.xz"
  ios_native_fetch_verified \
    "https://github.com/harfbuzz/harfbuzz/releases/download/${harfbuzz_ver}/harfbuzz-${harfbuzz_ver}.tar.xz" \
  "$harfbuzz_sha256" "$hb_archive"
  ios_native_fetch_verified \
    "https://downloads.sourceforge.net/project/freetype/freetype2/${freetype_ver}/freetype-${freetype_ver}.tar.xz" \
  "$freetype_sha256" "$ft_archive"

  tar -xJf "$hb_archive" -C "$work"
  tar -xJf "$ft_archive" -C "$work"

  ios_native_cmake_osx_args
  ios_native_clang_flags
  ncpu="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
  unset PKG_CONFIG_PATH PKG_CONFIG_LIBDIR CPATH CFLAGS CXXFLAGS LDFLAGS
  local_flag_join="${IOS_NATIVE_CLANG_FLAGS[*]}"
  IOS_NATIVE_CMAKE_OSX+=(
    -DCMAKE_C_COMPILER="$(xcrun --sdk "$MOXI_XCRUN_SDK" -find clang)"
    -DCMAKE_CXX_COMPILER="$(xcrun --sdk "$MOXI_XCRUN_SDK" -find clang++)"
    "-DCMAKE_C_FLAGS=$local_flag_join"
    "-DCMAKE_CXX_FLAGS=$local_flag_join"
  )

  ft_src="$work/freetype-${freetype_ver}"
  ft_build="$work/ft-build"
  mkdir -p "$ft_build"
  (
    cd "$ft_build"
    cmake "$ft_src" \
      "${IOS_NATIVE_CMAKE_OSX[@]}" \
      -DCMAKE_INSTALL_PREFIX="$libs_dir" \
      -DBUILD_SHARED_LIBS=OFF \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    cmake --build . --target install -j"$ncpu"
  )

  hb_src="$work/harfbuzz-${harfbuzz_ver}"
  hb_build="$work/hb-build"
  mkdir -p "$hb_build"
  (
    cd "$hb_build"
    if ! cmake "$hb_src" \
      "${IOS_NATIVE_CMAKE_OSX[@]}" \
      -DCMAKE_INSTALL_PREFIX="$libs_dir" \
      -DCMAKE_PREFIX_PATH="$libs_dir" \
      -DFREETYPE_INCLUDE_DIRS="$libs_dir/include/freetype2" \
      -DFREETYPE_LIBRARY="$libs_dir/lib/libfreetype.a" \
      -DBUILD_SHARED_LIBS=OFF \
      -DHB_BUILD_SUBSET=OFF \
      -DHB_HAVE_FREETYPE=ON \
      -DHB_HAVE_GLIB=OFF \
      -DHB_HAVE_GOBJECT=OFF \
      -DHB_HAVE_ICU=OFF \
      -DHB_HAVE_CORETEXT=OFF \
      -DHB_BUILD_UTILS=OFF \
      -DHB_BUILD_TESTS=OFF \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      >"$libs_dir/harfbuzz-cmake.log" 2>&1; then
      tail -n 30 "$libs_dir/harfbuzz-cmake.log" >&2
      echo "ios_harfbuzz_native.sh: HarfBuzz CMake configure failed" >&2
      exit 1
    fi
    if ! cmake --build . --target install -j"$ncpu" >>"$libs_dir/harfbuzz-cmake.log" 2>&1; then
      tail -n 30 "$libs_dir/harfbuzz-cmake.log" >&2
      echo "ios_harfbuzz_native.sh: HarfBuzz build failed" >&2
      exit 1
    fi
  )

  rm -rf "$work"
  trap - EXIT
  ios_native_cache_write "$libs_stamp" "${libs_key[@]}"
fi

if ! ios_native_cache_valid "$adapter_stamp" "${adapter_key[@]}" \
  || [[ ! -f "$adapter_out/harfbuzz_collection.o" ]]; then
  ios_native_clang ++ -std=c++17 -O2 -Wall -Wextra -Werror \
    -DMOXI_NO_FONTCONFIG \
    -I"$libs_dir/include/harfbuzz" -I"$libs_dir/include/freetype2" \
    -c "$collection_src" -o "$adapter_out/harfbuzz_collection.o"
  ios_native_cache_write "$adapter_stamp" "${adapter_key[@]}"
fi

: >"$linker_args"
{
  echo "$adapter_out/harfbuzz_collection.o"
  echo "$libs_dir/lib/libharfbuzz.a"
  echo "$libs_dir/lib/libfreetype.a"
  echo "-lc++"
  echo "-lz"
  echo "-lbz2"
} >>"$linker_args"