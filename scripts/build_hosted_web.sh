#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/hosted_app.sh
hosted_app "${1:-}"
out=${2:-$output/web}
mkdir -p "$out"
mojo build -j 2 native/hosts/portable_app.mojo "${flags[@]}" -D MOXI_WEB_HOST=1 --emit llvm -o "$out/app.ll"
python3 native/hosts/web-shared/retarget.py "$out/app.ll"
clang -target wasm64-unknown-unknown -Wno-override-module -O2 -c "$out/app.portable.ll" -o "$out/app.o"
lld -flavor wasm -mwasm64 --no-entry --export-table --export=__heap_base --allow-undefined \
    --export=moxi_app_{reset,destroy,input,text_input,frame,ink_input,import_kind,import_drawing,import_image,image_budget,prepare_image,finish_image,import_paths,drawing_copy,drawing_copy_slice} \
    -z stack-size=4194304 "$out/app.o" -o "$out/app.wasm"
bundle=("$out" "$id" "$title")
if [[ $id == vector-editor ]]; then
    bundle+=(--notice lettering-license assets/math/OFL.txt)
fi
python3 native/hosts/web-canvas/bundle.py "${bundle[@]}"
