#!/usr/bin/env bash
# Copy catalog fonts into the app bundle resources folder during the Xcode build (before signing).
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app=${MOXI_APP:-spring}
resources_dir="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}"
mkdir -p "$resources_dir"

copy_into_bundle() {
  local src=$1 name=$2
  if [[ ! -f "$src" ]]; then
    echo "ios_bundle_app_resources: missing $src" >&2
    exit 1
  fi
  cp -f "$src" "$resources_dir/$name"
}

case "$app" in
  vector-editor)
    copy_into_bundle "$repo_dir/assets/math/OFL.txt" "Lettering-OFL.txt"
    ;;
  formula-editor)
    copy_into_bundle "$repo_dir/assets/math/STIXTwoMath-Regular.otf" "STIXTwoMath-Regular.otf"
    ;;
  harfbuzz)
    copy_into_bundle "$repo_dir/tests/fixtures/fonts/MoxiTestPrimary.ttf" "MoxiTestPrimary.ttf"
    copy_into_bundle "$repo_dir/tests/fixtures/fonts/MoxiTestFallback.ttf" "MoxiTestFallback.ttf"
    copy_into_bundle "$repo_dir/tests/fixtures/fonts/MoxiTestWide.ttf" "MoxiTestWide.ttf"
    ;;
esac