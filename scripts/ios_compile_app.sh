#!/usr/bin/env bash
# Xcode runs this phase for the selected portable application.
set -euo pipefail
cd "$(dirname "$0")/.."
app=${MOXI_APP:-spring}
case "$app" in
  spring|counter) ;;
  *) echo "Unknown Moxi app: $app (expected spring or counter)" >&2; exit 2 ;;
esac
case "${PLATFORM_NAME:?}" in
  iphonesimulator) suffix=-simulator ;;
  iphoneos) suffix= ;;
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
target="arm64-apple-ios${IPHONEOS_DEPLOYMENT_TARGET:?}$suffix"
exec "$compiler" build -I src --target-triple "$target" --emit object \
  "examples/mobile/$app.mojo" -o "${SCRIPT_OUTPUT_FILE_0:?}"
