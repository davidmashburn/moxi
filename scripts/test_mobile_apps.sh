#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
mojo run -I src -I examples/mobile tests/mobile_app_models.mojo
for app in spring counter; do
  spring=0
  if [[ $app == spring ]]; then spring=1; fi
  mojo build -I src --emit object "examples/mobile/$app.mojo" -o "$build/$app.o"
  cc -std=c11 -Wall -Wextra -Werror -DMOXI_TEST_SPRING="$spring" \
    tests/mobile_app_abi.c "$build/$app.o" -lm -o "$build/$app"
  "$build/$app"
done
