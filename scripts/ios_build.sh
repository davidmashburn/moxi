#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"

developer_dir="${DEVELOPER_DIR:-}"
if [ -d /Applications/Xcode.app/Contents/Developer ]; then
  developer_dir=/Applications/Xcode.app/Contents/Developer
fi
export DEVELOPER_DIR="$developer_dir"

build_dir="${MOXI_IOS_BUILD_DIR:-output/ios-host-sim}"
mkdir -p "$build_dir"
build_dir="$(cd "$build_dir" && pwd)"
app_dir="$build_dir/MoxiHost.app"

xcodebuild -quiet \
  -project native/ios/MoxiHost.xcodeproj \
  -scheme MoxiHost \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$build_dir/DerivedData" \
  CONFIGURATION_BUILD_DIR="$build_dir" \
  ARCHS=arm64 \
  GCC_TREAT_WARNINGS_AS_ERRORS=YES \
  build

echo "Moxi iOS simulator app built: $app_dir"
file "$app_dir/MoxiHost"
