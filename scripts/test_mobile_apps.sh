#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
mojo run -I src -I examples/mobile tests/mobile_app_models.mojo
mojo run -I src tests/ripple_canvas.mojo
for app in spring counter ripple; do
  spring=0
  if [[ $app == spring ]]; then spring=1; fi
  ripple=0
  if [[ $app == ripple ]]; then ripple=1; fi
  mojo build -I src -I "examples/mobile/$app" -I examples/mobile --emit object native/hosts/portable_app.mojo -o "$build/$app.o"
  cc -std=c11 -Wall -Wextra -Werror -DMOXI_TEST_SPRING="$spring" -DMOXI_TEST_RIPPLE="$ripple" \
    tests/mobile_app_abi.c "$build/$app.o" -lm -o "$build/$app"
  "$build/$app"
done
