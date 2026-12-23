#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dir=examples/investigation-tools
out=dist/investigation-tools
mkdir -p "$out"
clang -O2 -Wall -Wextra -Werror -fobjc-arc -c "$dir/fixed_panel_io.m" -o "$out/fixed-panel-io.o"
link=(-Xlinker "$out/fixed-panel-io.o" -Xlinker -framework -Xlinker Foundation)
mojo build -I src -I examples/application-operations "${link[@]}" "$dir/fixed_panel.mojo" -o "$out/fixed-panel"
mojo build -I src -I examples/application-operations "${link[@]}" "$dir/fixed_panel_tests.mojo" -o "$out/fixed-panel-tests"
