#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-examples/mobile/vector-editor}
out=${2:-output/vector/web}
mkdir -p "$out"
mojo build native/hosts/portable_app.mojo -I src -I "$app" -I examples/mobile --emit llvm -o "$out/app.ll"
python3 experiments/browser-moxi/retarget.py "$out/app.ll"
clang -target wasm64-unknown-unknown -Wno-override-module -O2 -c "$out/app.portable.ll" -o "$out/app.o"
lld -flavor wasm -mwasm64 --no-entry --export-table --export=__heap_base --allow-undefined \
    --export=moxi_app_{reset,destroy,input,frame,ink_input,import_kind,import_drawing,import_paths,drawing_copy} \
    -z stack-size=4194304 "$out/app.o" -o "$out/app.wasm"
python3 native/hosts/web-canvas/bundle.py "$out" "$(basename "$app")"
