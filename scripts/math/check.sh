#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
work="${MOXI_D02_BUILD_DIR:-/tmp/moxi-d02}"
hb="${MOXI_HARFBUZZ_PREFIX:-/opt/homebrew/opt/harfbuzz}"
cd "$repo"
python3 tests/math_build_cache_test.py
bash scripts/math/build.sh --target full
for name in model editor ranges; do
  pixi run --frozen mojo run -I src "tests/math/$name.mojo" > "$work/$name-test.log" 2>&1
done
"$work/axis_demo" --self-test > "$work/axis_demo-test.log" 2>&1
clang -Wall -Wextra -Werror -fobjc-arc -fmodules -c tests/math/native_probe.m -o "$work/probe.o" > "$work/probe-build.log" 2>&1
native_link=(
  -Xlinker "$work/window.o" -Xlinker "$work/font.o" -Xlinker "$work/probe.o"
  -Xlinker "$hb/lib/libharfbuzz.dylib" -Xlinker -framework -Xlinker Cocoa
  -Xlinker -framework -Xlinker CoreText
)
for name in geometry performance native_acceptance axis_native marked_input font_session formula_axis_lesson; do
  if [[ "$name" == formula_axis_lesson ]]; then
    mojo_source="tests/$name.mojo"
    clang -std=c11 -Wall -Wextra -Werror -c tests/mobile_ios_stubs.c -o "$work/ios_stubs.o" > "$work/ios_stubs-build.log" 2>&1
    formula_link=("${native_link[@]}" -Xlinker "$work/ios_stubs.o")
  else
    mojo_source="tests/math/$name.mojo"
    formula_link=("${native_link[@]}")
  fi
  pixi run --frozen mojo build -I src -I examples/math "$mojo_source" "${formula_link[@]}" -o "$work/$name" > "$work/$name-build.log" 2>&1
  "$work/$name" > "$work/$name-test.log" 2>&1
done
export PYTHONPATH="$repo/python:$repo/experiments/math-backends${PYTHONPATH:+:$PYTHONPATH}"
"${MOXI_SYMPY_PYTHON:-python3}" tests/math/backend_test.py > "$work/backend-test.log" 2>&1
printf 'PASS math checks; logs in %s\n' "$work"
