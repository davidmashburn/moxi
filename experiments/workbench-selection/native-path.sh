#!/bin/bash
# Run on an unlocked macOS desktop from the repository root. CSV goes to stdout.
set -eu
experiment="$PWD/experiments/workbench-selection"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
patch -s -F0 -o "$scratch/window.mojo" examples/data_workbench.mojo < "$experiment/native-path.patch"
patch -s -F0 -o "$scratch/path-window.m" native/macos_window.m < "$experiment/native-path-draw.patch"
clang -O3 -Wall -Wextra -Werror -fobjc-arc -fmodules -I "$scratch" -I native \
    -c "$experiment/native-path-input.m" -o "$scratch/input.o"
pixi run mojo build -O3 -I src -Xlinker "$scratch/input.o" -Xlinker -framework -Xlinker Cocoa \
    "$scratch/window.mojo" -o "$scratch/run" >&2
cd "$scratch"
printf 'key,x,y\n1000,1,\n2000,2,5\n' > 3.csv
export MOXI_NATIVE_TIMING=1 MOXI_NATIVE_TIMING_FILE=''
unset MOXI_PATH_CAPTURE MOXI_PATH_FORCE_REBUILD
run() {
    if [[ $1 == rebuild ]]; then export MOXI_PATH_FORCE_REBUILD=1; else unset MOXI_PATH_FORCE_REBUILD; fi
    if ! ./run > "$1-$2.log" 2>&1; then tail -10 "$1-$2.log" >&2; exit 1; fi
}
for pair in 1 2 3 4; do
    modes=(rebuild reuse)
    if (( pair % 2 == 0 )); then modes=(reuse rebuild); fi
    for mode in "${modes[@]}"; do run "$mode" "$pair"; done
done
for mode in rebuild reuse; do
    mkdir "$mode"
    MOXI_PATH_CAPTURE="$scratch/$mode" run "$mode" capture
done
python3 "$experiment/native-path-results.py" "$scratch"
