#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

app=${1:-spring}
case "$app" in
  spring) display_name="Spring Study"; bundle_id=org.moxi.host-demo; subdir="" ;;
  counter) display_name=Counter; bundle_id=org.moxi.counter; subdir=/counter ;;
  *) echo "Usage: $0 [spring|counter]" >&2; exit 2 ;;
esac
if [[ $# -gt 1 ]]; then echo "Usage: $0 [spring|counter]" >&2; exit 2; fi
if ! compiler=$(command -v mojo); then
  exec pixi run --manifest-path "$repo_dir/pixi.toml" bash scripts/ios_build.sh "$app"
fi

build_dir="${MOXI_IOS_BUILD_DIR:-output/ios-host-sim}$subdir"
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
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$build_dir/DerivedData" \
  CONFIGURATION_BUILD_DIR="$build_dir" \
  "MOXI_MOJO=$compiler" \
  "MOXI_APP=$app" \
  "MOXI_APP_DISPLAY_NAME=$display_name" \
  "PRODUCT_BUNDLE_IDENTIFIER=$bundle_id" \
  ARCHS=arm64 \
  "${build_settings[@]}" \
  build

echo "Moxi iOS simulator app built: $app_dir"
file "$app_dir/MoxiHost"
