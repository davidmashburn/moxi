#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

app=${1:-spring}
destination=${2:-simulator}
layout=${3:-touch}
# shellcheck source=ios_app_registry.sh
source "$(dirname "$0")/ios_app_registry.sh"
usage="Usage: $0 [$(ios_app_usage_suffix)] [simulator|device|mac] [touch|desktop (ripple only)]"
case "$destination" in
  simulator)
    xcode_destination='generic/platform=iOS Simulator'
    default_build=output/ios-host-sim
    MOXI_IOS_NATIVE_PLATFORM=simulator
    native_sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
    ;;
  device)
    # Compile the iPhone/iPad binary without provisioning or installing it.
    xcode_destination='generic/platform=iOS'
    default_build=output/ios-device
    MOXI_IOS_NATIVE_PLATFORM=iphoneos
    native_sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
    ;;
  mac)
    xcode_destination='platform=macOS,variant=Mac Catalyst,arch=arm64'
    default_build=output/mac-catalyst
    MOXI_IOS_NATIVE_PLATFORM=macabi
    native_sdk="$(xcrun --sdk macosx --show-sdk-path)"
    ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
export MOXI_IOS_NATIVE_PLATFORM
ios_app_resolve_metadata "$app" || { echo "$usage" >&2; exit 2; }
display_name=$MOXI_IOS_DISPLAY_NAME
bundle_id=$MOXI_IOS_BUNDLE_ID
subdir=$MOXI_IOS_SUBDIR
if [[ $# -gt 3 || ( $# -eq 3 && $app != ripple ) ]]; then echo "$usage" >&2; exit 2; fi
case "$layout" in
  touch) desktop_layout=0 ;;
  desktop) desktop_layout=1; subdir="$subdir-desktop" ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
if ! compiler=$(command -v mojo); then
  exec pixi run --manifest-path "$repo_dir/pixi.toml" bash scripts/ios_build.sh "$@"
fi

build_dir="${MOXI_IOS_BUILD_DIR:-$default_build}$subdir"
mkdir -p "$build_dir"
build_dir="$(cd "$build_dir" && pwd)"
app_dir="$build_dir/MoxiHost.app"

# Avoid host SDKROOT / CPATH leakage from the parent environment.
unset SDKROOT CPATH LIBRARY_PATH DYLD_LIBRARY_PATH
export SDKROOT="$native_sdk"
export ARCHS=arm64
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-15.0}"

native_deps_base="${MOXI_IOS_NATIVE_DEPS_BASE:-${MOXI_IOS_BUILD_DIR:-$default_build}}"
native_deps_base="${native_deps_base%/}"
native_root="$(cd "$native_deps_base" && pwd)/DerivedData/native-$destination"
export MOXI_HARFBUZZ_LIBS_DIR="$native_root/harfbuzz-libs"
mkdir -p "$MOXI_HARFBUZZ_LIBS_DIR"

harfbuzz_ldflags=()
math_ldflags=()
metal_ldflags=()

if [[ "$app" == harfbuzz && -z "${MOXI_SKIP_IOS_HARFBUZZ:-}" ]]; then
  derived="$native_root/harfbuzz-app"
  mkdir -p "$derived"
  export DERIVED_FILE_DIR="$derived"
  export MOXI_HARFBUZZ_ADAPTER_DIR="$derived"
  bash scripts/ios_harfbuzz_native.sh
  while IFS= read -r arg; do harfbuzz_ldflags+=("$arg"); done <"$derived/linker.args"
fi

if [[ "$app" == metal-scene && -z "${MOXI_SKIP_IOS_METAL:-}" ]]; then
  derived="$native_root/metal-app"
  export DERIVED_FILE_DIR="$derived"
  mkdir -p "$derived"
  bash scripts/ios_metal_native.sh
  while IFS= read -r arg; do metal_ldflags+=("$arg"); done <"$derived/metal_linker.args"
fi

if [[ "$app" == formula-editor && -z "${MOXI_SKIP_IOS_MATH:-}" ]]; then
  derived="$native_root/math-app"
  export MOXI_HARFBUZZ_ADAPTER_DIR="$native_root/harfbuzz-app"
  mkdir -p "$derived" "$MOXI_HARFBUZZ_ADAPTER_DIR"
  export DERIVED_FILE_DIR="$derived"
  bash scripts/ios_math_native.sh
  while IFS= read -r arg; do math_ldflags+=("$arg"); done <"$derived/math_linker.args"
fi

build_settings=(GCC_TREAT_WARNINGS_AS_ERRORS=YES)
if [[ $MOXI_IOS_ROTATABLE_TABLET == 1 ]]; then
  plist="$build_dir/RotatableInfo.plist"
  cp native/ios/Info.plist "$plist"
  plutil -insert 'UISupportedInterfaceOrientations~ipad' -json '["UIInterfaceOrientationPortrait","UIInterfaceOrientationPortraitUpsideDown","UIInterfaceOrientationLandscapeLeft","UIInterfaceOrientationLandscapeRight"]' "$plist"
  build_settings+=("INFOPLIST_FILE=$plist")
fi
if [[ $MOXI_IOS_DOCUMENT_SERVICES == 0 ]]; then
  build_settings+=("GCC_PREPROCESSOR_DEFINITIONS=\$(inherited) MOXI_NO_DOCUMENT_SERVICES=1"
    "EXCLUDED_SOURCE_FILE_NAMES=\$(inherited) MoxiDrawings.m MoxiInkLibrary.m MoxiSVGImport.m MoxiExportStream.m MoxiRecoveryLog.m MoxiRasterExport.m MoxiInkRaster.m moxi_ink_journal.c moxi_ink_quota.c")
fi
if ((${#harfbuzz_ldflags[@]})); then
  hb_extra=""
  for arg in "${harfbuzz_ldflags[@]}"; do hb_extra+=" $arg"; done
  build_settings+=("OTHER_LDFLAGS=\$(inherited)${hb_extra}")
fi
if ((${#math_ldflags[@]})); then
  math_extra=""
  for arg in "${math_ldflags[@]}"; do math_extra+=" $arg"; done
  if ((${#harfbuzz_ldflags[@]})); then
    build_settings[-1]="OTHER_LDFLAGS=\$(inherited)${hb_extra}${math_extra}"
  else
    build_settings+=("OTHER_LDFLAGS=\$(inherited)${math_extra}")
  fi
fi
if ((${#metal_ldflags[@]})); then
  metal_extra=""
  for arg in "${metal_ldflags[@]}"; do metal_extra+=" $arg"; done
  if ((${#harfbuzz_ldflags[@]})) || ((${#math_ldflags[@]})); then
    build_settings[-1]="${build_settings[-1]}${metal_extra}"
  else
    build_settings+=("OTHER_LDFLAGS=\$(inherited)${metal_extra}")
  fi
fi
if [[ -n "${MOXI_CLANG_FRAGMENT_DIR:-}" ]]; then
  mkdir -p "$MOXI_CLANG_FRAGMENT_DIR"
  fragment_dir="$(cd "$MOXI_CLANG_FRAGMENT_DIR" && pwd)"
  mkdir -p "$fragment_dir/bin"
  ln -sf "$repo_dir/scripts/check_apple_desktop_build.py" "$fragment_dir/bin/mojo"
  build_settings+=("MOXI_BOUNDARY_TRACE=$fragment_dir" "MOXI_BOUNDARY_mojo=$compiler")
  compiler="$fragment_dir/bin/mojo"
  build_settings+=("OTHER_CFLAGS=\$(inherited) -gen-cdb-fragment-path \"$fragment_dir\"")
fi
xcodebuild -quiet \
  -project native/ios/MoxiHost.xcodeproj \
  -scheme MoxiHost \
  -configuration Debug \
  -destination "$xcode_destination" \
  -derivedDataPath "$build_dir/DerivedData" \
  CONFIGURATION_BUILD_DIR="$build_dir" \
  "MOXI_MOJO=$compiler" \
  "MOXI_APP=$app" \
  "MOXI_DESKTOP_LAYOUT=$desktop_layout" \
  "MOXI_APP_DISPLAY_NAME=$display_name" \
  "PRODUCT_BUNDLE_IDENTIFIER=$bundle_id" \
  ARCHS=arm64 \
  "${build_settings[@]}" \
  build

echo "Built $app for $destination: $app_dir"
if [[ $destination == mac ]]; then
  file "$app_dir/Contents/MacOS/MoxiHost"
  if [[ "$app" == formula-editor || "$app" == harfbuzz ]]; then
    resources="$app_dir/Contents/Resources"
    if [[ "$app" == formula-editor ]]; then
      [[ -f "$resources/STIXTwoMath-Regular.otf" ]] || { echo "Missing bundled math font in $resources" >&2; exit 1; }
    fi
    if [[ "$app" == harfbuzz ]]; then
      for f in MoxiTestPrimary.ttf MoxiTestFallback.ttf MoxiTestWide.ttf; do
        [[ -f "$resources/$f" ]] || { echo "Missing bundled test font $f in $resources" >&2; exit 1; }
      done
    fi
  fi
else
  file "$app_dir/MoxiHost"
  if [[ "$app" == formula-editor || "$app" == harfbuzz ]]; then
    if [[ "$app" == formula-editor ]]; then
      [[ -f "$app_dir/STIXTwoMath-Regular.otf" ]] \
        || { echo "Missing STIXTwoMath-Regular.otf in $app_dir" >&2; exit 1; }
    fi
    if [[ "$app" == harfbuzz ]]; then
      for f in MoxiTestPrimary.ttf MoxiTestFallback.ttf MoxiTestWide.ttf; do
        [[ -f "$app_dir/$f" ]] || { echo "Missing bundled test font $f" >&2; exit 1; }
      done
    fi
  fi
fi