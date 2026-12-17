#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
mojo run -I src -I examples/mobile tests/mobile_app_models.mojo
mojo run -I src tests/ripple_canvas.mojo
for app in spring counter ripple theme; do
  test_kind=$(tr '[:lower:]' '[:upper:]' <<< "$app")
  mojo build -I src -I "examples/mobile/$app" -I examples/mobile --emit object native/hosts/portable_app.mojo -o "$build/$app.o"
  cc -std=c11 -Wall -Wextra -Werror "-DMOXI_TEST_$test_kind=1" \
    tests/mobile_app_abi.c native/hosts/mojo_apple_runtime.c "$build/$app.o" -lm -o "$build/$app"
  "$build/$app"
done
mojo build -I src -I tests/hosted_app_lifetime --emit object native/hosts/portable_app.mojo -o "$build/lifetime.o"
cc -std=c11 -Wall -Wextra -Werror tests/hosted_app_lifetime.c \
  "$build/lifetime.o" -o "$build/lifetime"
"$build/lifetime"
