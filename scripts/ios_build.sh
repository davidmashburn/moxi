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
usage="Usage: $0 [spring|counter|ripple|theme] [simulator|mac] [touch|desktop (ripple only)]"
case "$destination" in
  simulator) xcode_destination='generic/platform=iOS Simulator'; default_build=output/ios-host-sim ;;
  mac) xcode_destination='platform=macOS,variant=Mac Catalyst,arch=arm64'; default_build=output/mac-catalyst ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
case "$app" in
  spring) display_name="Spring Study"; bundle_id=org.moxi.host-demo; subdir="" ;;
  theme) display_name="Theme Showcase"; bundle_id=org.moxi.theme; subdir=/theme ;;
  ripple) display_name="Ripple Tank"; bundle_id=org.moxi.ripple; subdir=/ripple ;;
  counter) display_name=Counter; bundle_id=org.moxi.counter; subdir=/counter ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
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

build_settings=(GCC_TREAT_WARNINGS_AS_ERRORS=YES)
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
else
  file "$app_dir/MoxiHost"
fi
