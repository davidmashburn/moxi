#!/bin/bash
# Paired comparison on an unlocked macOS desktop. Run from the repository root.
set -eu
experiment=experiments/workbench-selection
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
patch -s -F0 -o "$scratch/window.mojo" examples/data_workbench.mojo < "$experiment/native-filter.patch"
patch -s -F0 -o "$scratch/parts.m" native/macos_window.m < "$experiment/native-draw.patch"
flags=(-O3 -Wall -Wextra -Werror -fobjc-arc -fmodules -I native)
clang "${flags[@]}" -c "$experiment/native-draw-input.m" -o "$scratch/input.o"
for mode in ordinary parts; do
    source=native/macos_window.m
    if [[ $mode == parts ]]; then source="$scratch/parts.m"; fi
    clang "${flags[@]}" -c "$source" -o "$scratch/$mode.o"
    pixi run mojo build -O3 -I src -Xlinker "$scratch/$mode.o" -Xlinker "$scratch/input.o" \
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
