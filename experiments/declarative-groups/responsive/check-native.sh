#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/moxi-responsive-native.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT
clang -O1 -Wall -Wextra -Werror -fobjc-arc -c experiments/declarative-groups/responsive/native_probe.m -o "$build_dir/probe.o"
pixi run --locked mojo build -I src -I experiments/declarative-groups/responsive -Xlinker "$build_dir/probe.o" -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker QuartzCore experiments/declarative-groups/responsive/native_check.mojo -o "$build_dir/check"
"$build_dir/check" "$@"
MOXI_RESPONSIVE_SEMANTIC_KEY=1 "$build_dir/check" "$@"
