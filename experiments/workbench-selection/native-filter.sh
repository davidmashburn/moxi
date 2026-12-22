#!/bin/bash
# Run from the repository root with an unlocked macOS desktop.
set -eu
experiment=experiments/workbench-selection
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
patch -s -o "$scratch/window.mojo" examples/data_workbench.mojo < "$experiment/native-filter.patch"
clang -O3 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/macos_window.m -o "$scratch/window.o"
clang -O3 -Wall -Wextra -Werror -fobjc-arc -c native/tests/macos_input_metrics.m -o "$scratch/metrics.o"
clang -std=c11 -O3 -Wall -Wextra -Werror -c "$experiment/native-filter-input.c" -o "$scratch/input.o"
pixi run mojo build -O3 -I src -Xlinker "$scratch/window.o" -Xlinker "$scratch/input.o" -Xlinker "$scratch/metrics.o" \
    -Xlinker -framework -Xlinker Cocoa "$scratch/window.mojo" -o "$scratch/run" >&2
for run in 1 2 3; do
    if ! MOXI_NATIVE_TIMING=1 MOXI_NATIVE_TIMING_FILE='' "$scratch/run" > "$scratch/$run.log" 2>&1; then
        tail -10 "$scratch/$run.log" >&2
        exit 1
    fi
done
python3 "$experiment/native-filter-trace.py" "$scratch/1.log" "$scratch/2.log" "$scratch/3.log"
