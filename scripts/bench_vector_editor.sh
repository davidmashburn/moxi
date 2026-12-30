#!/usr/bin/env bash
# Headless Apple silicon workspace checks. Every run owns its output folder.
set -euo pipefail
cd "$(dirname "$0")/.."
unset SDKROOT DERIVED_FILE_DIR ARCHS IPHONEOS_DEPLOYMENT_TARGET
if [[ "$(uname -s)-$(uname -m)" != Darwin-arm64 ]]; then
  echo 'The Quartz workspace benchmark requires an Apple silicon Mac.' >&2
  exit 2
fi
if [[ $# != 0 && $# != 6 && $# != 7 ]]; then
  echo 'Usage: bench_vector_editor.sh [MARKS spread|dense|edges|edgegroups POINTS history|base SCALE pixels|count [queries|opacity|upper|long|long-opacity|stroke-limit|match|recent|fixture|bucket|translucent]]' >&2
  exit 2
fi
if (( $# == 0 )); then set -- 10000 spread 2 history 1 pixels; fi
[[ $1 =~ ^[1-9][0-9]{0,6}$ && $1 -le 1000000 &&
   $2 =~ ^(spread|dense|edges|edgegroups)$ &&
   $3 =~ ^([2-9]|[12][0-9]|3[0-2])$ && $4 =~ ^(history|base)$ &&
   $5 =~ ^[12]$ && $6 =~ ^(count|pixels)$ &&
   ${7:-queries} =~ ^(queries|opacity|upper|long(-opacity)?|stroke-limit|match|recent|fixture|bucket|translucent(-bypass|-soak|-fresh|-failure|-cold)?)$ ]] ||
   { echo 'Invalid fixture, stream or display setting' >&2; exit 2; }

if [[ ${7:-} == stroke-limit && "$1 $2 $3 $6" != '1 spread 2 count' ]] ||
   [[ ${7:-} == long* && ( $6 != pixels || $1 -gt 999998 ) ]]; then
  echo 'Use 1 spread 2 with count for stroke-limit or up to 999998 marks with pixels for long tests.' >&2
  exit 2
fi
if [[ ${7:-} == recent && ( "$4 $6" != 'base pixels' || $1 -lt 1024 || $1 -gt 999996 ) ]]; then
  echo 'Use 1024 to 999996 marks with base pixels for recent.' >&2
  exit 2
fi
if [[ ${7:-} == match && "$1 $2 $3 $4 $6" != '999900 spread 2 base count' ]]; then
  echo 'Use 999900 spread 2 base with count for match.' >&2
  exit 2
fi
if [[ ${7:-} == bucket ]] && {
   [[ "$2 $3 $4 $5 $6" != 'spread 2 base 2 pixels' ]] ||
   (( $1 < 4005 || $1 > 64005 || ($1 - 5) % 4 != 0 ))
}; then
  echo 'Use 4N + 5 marks (1000 to 16000 per range) with spread 2 base 2 pixels for bucket.' >&2
  exit 2
fi
if [[ ${7:-} == upper && $4 != base ]]; then
  echo 'The upper-layer fixture requires a base stream.' >&2
  exit 2
fi

if [[ ${7:-} == fixture ]]; then
  mkdir -p output
fi
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
mojo build -I src -I examples/mobile/vector-editor -I examples/mobile \
  --emit object native/hosts/portable_app.mojo -o "$build/app.o"
flags=(-std=c17 -O2 -Wall -Wextra -Werror)
for file in native/hosts/{mojo_apple_runtime,moxi_ink_cache,moxi_ink_journal}.c \
    tests/{host_file_export_host,mobile_ios_stubs}.c; do
  clang "${flags[@]}" -c "$file" -o "$build/$(basename "$file").o"
done
clang "${flags[@]}" -fobjc-arc tests/vector_workspace_bench.m "$build"/*.o \
  -framework Foundation -framework CoreGraphics -lm -o "$build/bench"
"$build/bench" "${@:1:6}" "$build" "${@:7}"
