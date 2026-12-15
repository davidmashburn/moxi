#!/bin/bash
# Paired comparison on an unlocked macOS desktop. Run from the repository root.
set -eu
experiment=experiments/workbench-selection
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
patch -s -F0 -o "$scratch/window.mojo" examples/data_workbench.mojo < "$experiment/native-filter.patch"
bash native/tests/build_timing_probe.sh parts "$scratch"
flags=(-O3 -Wall -Wextra -Werror -fobjc-arc -fmodules -I native)
clang "${flags[@]}" -c native/tests/macos_input_metrics.m -o "$scratch/metrics.o"
clang -std=c11 -O3 -Wall -Wextra -Werror -c "$experiment/native-draw-input.c" -o "$scratch/input.o"
clang "${flags[@]}" -c native/macos_window.m -o "$scratch/ordinary.o"
for mode in ordinary parts; do
    pixi run mojo build -O3 -I src -Xlinker "$scratch/$mode.o" -Xlinker "$scratch/input.o" -Xlinker "$scratch/metrics.o" \
        -Xlinker -framework -Xlinker Cocoa "$scratch/window.mojo" -o "$scratch/$mode" >&2
done
run() {
    if ! MOXI_NATIVE_TIMING=1 MOXI_NATIVE_TIMING_FILE='' "$scratch/$1" > "$scratch/$2.log" 2>&1; then
        tail -10 "$scratch/$2.log" >&2
        exit 1
    fi
}
unset MOXI_DRAW_CAPTURE
for pair in 1 2 3 4; do
    modes=(ordinary parts)
    if (( pair % 2 == 0 )); then modes=(parts ordinary); fi
    for mode in "${modes[@]}"; do run "$mode" "$mode-$pair"; done
done
for mode in ordinary parts; do
    mkdir "$scratch/$mode-images"
    MOXI_DRAW_CAPTURE="$scratch/$mode-images" run "$mode" "$mode-capture"
done
python3 "$experiment/native-draw-results.py" "$scratch"
