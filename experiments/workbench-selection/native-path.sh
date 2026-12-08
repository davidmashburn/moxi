#!/bin/bash
# Run on an unlocked macOS desktop from the repository root. CSV goes to stdout.
set -eu
fixture=native-path
case ${1:-path} in
    path) modes=(rebuild reuse) ;;
    publication) modes=(split combined) ;;
    sort) modes=(rebuild reuse); fixture=native-sort ;;
    *) echo "Usage: $0 [path|publication|sort]" >&2; exit 2 ;;
esac
experiment="$PWD/experiments/workbench-selection"
evidence=${MOXI_PATH_EVIDENCE_DIR:-}
if [[ -n $evidence ]]; then
    mkdir -p "$evidence"
    evidence=$(cd "$evidence" && pwd)
fi
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
patch -s -F0 -o "$scratch/window.mojo" examples/data_workbench.mojo < "$experiment/$fixture.patch"
patch -s -F0 -o "$scratch/path-window.m" native/macos_window.m < "$experiment/native-path-draw.patch"
clang -O3 -Wall -Wextra -Werror -fobjc-arc -fmodules -I "$scratch" -I native \
    -c "$experiment/$fixture-input.m" -o "$scratch/input.o"
pixi run mojo build -O3 -I src -Xlinker "$scratch/input.o" -Xlinker -framework -Xlinker Cocoa \
    "$scratch/window.mojo" -o "$scratch/run" >&2
cd "$scratch"
printf 'key,x,y\n1000,1,\n2000,2,5\n' > 3.csv
export MOXI_NATIVE_TIMING=1 MOXI_NATIVE_TIMING_FILE=''
unset MOXI_PATH_CAPTURE MOXI_PATH_FORCE_REBUILD MOXI_PATH_SPLIT_PUBLICATION
run() {
    if [[ $1 == rebuild ]]; then export MOXI_PATH_FORCE_REBUILD=1; else unset MOXI_PATH_FORCE_REBUILD; fi
    if [[ $1 == combined || $fixture == native-sort ]]; then unset MOXI_PATH_SPLIT_PUBLICATION; else export MOXI_PATH_SPLIT_PUBLICATION=1; fi
    if ! ./run > "$1-$2.log" 2>&1; then tail -10 "$1-$2.log" >&2; exit 1; fi
}
for pair in 1 2 3 4; do
    order=("${modes[@]}")
    if (( pair % 2 == 0 )); then order=("${modes[1]}" "${modes[0]}"); fi
    for mode in "${order[@]}"; do run "$mode" "$pair"; done
done
for mode in "${modes[@]}"; do
    mkdir "$mode"
    MOXI_PATH_CAPTURE="$scratch/$mode" run "$mode" capture
done
python3 "$experiment/$fixture-results.py" "$scratch" "${modes[@]}"
if [[ -n $evidence ]]; then
    for mode in "${modes[@]}"; do
        cp -R "$mode" "$evidence/"
        cp "$mode-capture.log" "$evidence/"
    done
fi
