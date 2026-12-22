#!/usr/bin/env bash
# Xcode runs this phase for the selected portable application.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=ios_app_registry.sh
source "$(dirname "$0")/ios_app_registry.sh"
app=${MOXI_APP:-spring}
ios_app_resolve_metadata "$app" || exit 2
case "${PLATFORM_NAME:?}" in
  iphonesimulator) suffix=-simulator ;;
  iphoneos) suffix= ;;
  macosx)
    [[ ${EFFECTIVE_PLATFORM_NAME:-} == -maccatalyst ]] || { echo "Expected a Mac Catalyst build" >&2; exit 2; }
    suffix=-macabi ;;
  *) echo "Unsupported Apple platform: $PLATFORM_NAME" >&2; exit 2 ;;
esac
if [[ " ${ARCHS:?} " != " arm64 " ]]; then
  echo "The portable iOS app requires ARCHS=arm64 (received: $ARCHS)" >&2
  exit 2
fi
compiler=${MOXI_MOJO:-mojo}
if ! command -v "$compiler" >/dev/null && [[ -x .pixi/envs/default/bin/mojo ]]; then
  compiler="$PWD/.pixi/envs/default/bin/mojo"
fi
target="arm64-apple-${LLVM_TARGET_TRIPLE_OS_VERSION:-ios${IPHONEOS_DEPLOYMENT_TARGET:?}}$suffix"
exec "$compiler" build -D "MOXI_DESKTOP_LAYOUT=${MOXI_DESKTOP_LAYOUT:-0}" -D "MOXI_PORTABLE_HOST=1" -I src -I "examples/mobile/$app" -I examples/mobile --target-triple "$target" --emit object \
  native/hosts/portable_app.mojo -o "${SCRIPT_OUTPUT_FILE_0:?}"
