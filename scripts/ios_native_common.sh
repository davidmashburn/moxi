#!/usr/bin/env bash
# Shared Clang/SDK helpers for iOS simulator and Mac Catalyst native dependency builds.
set -euo pipefail

ios_native_repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# MOXI_IOS_NATIVE_PLATFORM: simulator | macabi (set by ios_build.sh when unset we infer from SDKROOT).
ios_native_resolve_platform() {
  if [[ -n "${MOXI_IOS_NATIVE_PLATFORM:-}" ]]; then
    return 0
  fi
  local sdk="${SDKROOT:?}"
  case "$sdk" in
    *iphonesimulator*) MOXI_IOS_NATIVE_PLATFORM=simulator ;;
    *iPhoneOS*|*iphoneos*) MOXI_IOS_NATIVE_PLATFORM=iphoneos ;;
    *MacOSX*|*macosx*) MOXI_IOS_NATIVE_PLATFORM=macabi ;;
    *) echo "ios_native_common: cannot infer platform from SDKROOT=$sdk" >&2; return 2 ;;
  esac
  export MOXI_IOS_NATIVE_PLATFORM
}

ios_native_platform_config() {
  ios_native_resolve_platform
  local min="${IPHONEOS_DEPLOYMENT_TARGET:-15.0}"
  local arch="${ARCHS%% *}"
  [[ -n "$arch" ]] || arch=arm64

  MOXI_IOS_ARCH=$arch
  MOXI_IOS_MIN_VERSION=$min

  case "$MOXI_IOS_NATIVE_PLATFORM" in
    simulator)
      MOXI_XCRUN_SDK=iphonesimulator
      MOXI_CLANG_TRIPLE="${arch}-apple-ios${min}-simulator"
      MOXI_DEPLOY_FLAG=(-mios-simulator-version-min="$min")
      MOXI_CMAKE_OSX_SYSROOT="${SDKROOT:-$(xcrun --sdk iphonesimulator --show-sdk-path)}"
      MOXI_CMAKE_SYSTEM_NAME=iOS
      ;;
    macabi)
      MOXI_XCRUN_SDK=macosx
      MOXI_CLANG_TRIPLE="${arch}-apple-ios${min}-macabi"
      MOXI_DEPLOY_FLAG=(-miphoneos-version-min="$min")
      MOXI_CMAKE_OSX_SYSROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
      MOXI_MACABI_FRAMEWORKS="$MOXI_CMAKE_OSX_SYSROOT/System/iOSSupport/System/Library/Frameworks"
      MOXI_CMAKE_SYSTEM_NAME=iOS
      MOXI_CMAKE_MAC_CATALYST=YES
      ;;
    iphoneos)
      MOXI_XCRUN_SDK=iphoneos
      MOXI_CLANG_TRIPLE="${arch}-apple-ios${min}"
      MOXI_DEPLOY_FLAG=(-miphoneos-version-min="$min")
      MOXI_CMAKE_OSX_SYSROOT="${SDKROOT:-$(xcrun --sdk iphoneos --show-sdk-path)}"
      MOXI_CMAKE_SYSTEM_NAME=iOS
      ;;
    *)
      echo "ios_native_common: unsupported MOXI_IOS_NATIVE_PLATFORM=$MOXI_IOS_NATIVE_PLATFORM" >&2
      return 2
      ;;
  esac
  export MOXI_IOS_ARCH MOXI_IOS_MIN_VERSION MOXI_XCRUN_SDK MOXI_CLANG_TRIPLE
  export MOXI_CMAKE_OSX_SYSROOT MOXI_CMAKE_SYSTEM_NAME
  export MOXI_DEPLOY_FLAG
}

ios_native_clang_flags() {
  ios_native_platform_config
  IOS_NATIVE_CLANG_FLAGS=(
    -arch "$MOXI_IOS_ARCH"
    -isysroot "$MOXI_CMAKE_OSX_SYSROOT"
    -target "$MOXI_CLANG_TRIPLE"
    "${MOXI_DEPLOY_FLAG[@]}"
  )
  if [[ "$MOXI_IOS_NATIVE_PLATFORM" == macabi ]]; then
    IOS_NATIVE_CLANG_FLAGS+=(
      -iframework "$MOXI_MACABI_FRAMEWORKS"
      -F"$MOXI_MACABI_FRAMEWORKS"
    )
  fi
}

ios_native_cmake_osx_args() {
  ios_native_platform_config
  IOS_NATIVE_CMAKE_OSX=(
    -DCMAKE_SYSTEM_NAME="$MOXI_CMAKE_SYSTEM_NAME"
    -DCMAKE_OSX_ARCHITECTURES="$MOXI_IOS_ARCH"
    -DCMAKE_OSX_SYSROOT="$MOXI_CMAKE_OSX_SYSROOT"
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MOXI_IOS_MIN_VERSION"
  )
  if [[ "${MOXI_CMAKE_MAC_CATALYST:-}" == YES ]]; then
    IOS_NATIVE_CMAKE_OSX+=(
      -DCMAKE_XCODE_ATTRIBUTE_SUPPORTS_MACCATALYST=YES
      -DCMAKE_XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS="iphoneos iphonesimulator macosx"
    )
  fi
}

ios_native_shasum_file() {
  local path=$1
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$path" | awk '{print $1}'
  else
    sha256sum "$path" | awk '{print $1}'
  fi
}

ios_native_shasum_stdin() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | awk '{print $1}'
  else
    sha256sum | awk '{print $1}'
  fi
}

# Download URL to a file and verify SHA-256 before callers unpack it.
ios_native_fetch_verified() {
  local url=$1 expected=$2 dest=$3
  local tmp
  tmp="$(mktemp)"
  trap 'rm -f "$tmp"' RETURN
  curl -fsSL "$url" -o "$tmp"
  local got
  got="$(ios_native_shasum_file "$tmp")"
  if [[ "$got" != "$expected" ]]; then
    echo "ios_native_fetch_verified: checksum mismatch for $url" >&2
    echo "  expected: $expected" >&2
    echo "  got:      $got" >&2
    return 1
  fi
  mv "$tmp" "$dest"
  trap - RETURN
}

ios_native_cache_key() {
  # Prints a single-line cache fingerprint from arguments (paths, strings).
  local item hasher=(ios_native_shasum_stdin)
  {
    for item in "$@"; do
      if [[ -f "$item" ]]; then
        printf 'file:%s:%s\n' "$item" "$(ios_native_shasum_file "$item")"
      else
        printf 'val:%s\n' "$item"
      fi
    done
  } | "${hasher[@]}"
}

ios_native_cache_valid() {
  local stamp=$1; shift
  local key_file="${stamp%.stamp}.stamp.key"
  [[ -f "$stamp" ]] || return 1
  [[ -f "$key_file" ]] || return 1
  local want got
  want="$(cat "$key_file")"
  got="$(ios_native_cache_key "$@")"
  [[ "$want" == "$got" ]]
}

ios_native_cache_write() {
  local stamp=$1; shift
  local key_file="${stamp%.stamp}.stamp.key"
  mkdir -p "$(dirname "$stamp")"
  ios_native_cache_key "$@" >"$key_file"
  touch "$stamp"
}

ios_native_clang() {
  local kind=$1
  shift
  xcrun --sdk "$MOXI_XCRUN_SDK" "clang${kind}" "${IOS_NATIVE_CLANG_FLAGS[@]}" "$@"
}