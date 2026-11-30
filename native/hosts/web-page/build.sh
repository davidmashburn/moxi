#!/usr/bin/env bash
set -euo pipefail
host="$(cd "$(dirname "$0")" && pwd)"
here="$(cd "${1:?pass an app directory containing app.mojo}" && pwd)"
repo="$(cd "$host/../../.." && pwd)"
# An existing identical environment can be reused without installing in this checkout.
manifest="${MOXI_PIXI_MANIFEST:-$repo/pixi.toml}"
mkdir -p "$here/dist"
mojo() { pixi run --manifest-path "$manifest" mojo "$@"; }
mojo --version > "$here/dist/toolchain.txt"
clang --version >> "$here/dist/toolchain.txt"
lld_path="$(dirname "$manifest")/.pixi/envs/default/bin/lld"
"$lld_path" -flavor wasm --version >> "$here/dist/toolchain.txt"
grep -q 'Mojo 1.1.0 (8189361e)' "$here/dist/toolchain.txt" || { echo 'Unvalidated Mojo compiler'; exit 2; }
grep -q 'Apple clang version 21.0.0 (clang-2100.3.34.2)' "$here/dist/toolchain.txt" || { echo 'Unvalidated Clang compiler'; exit 2; }
grep -q '^LLD 24.0.0$' "$here/dist/toolchain.txt" || { echo 'Unvalidated Wasm linker'; exit 2; }
mojo build "$host/browser.mojo" -I "$here" -I "$repo/src" -I "$repo/experiments/shared" --emit llvm -o "$here/dist/page.ll"
python3 "$repo/experiments/browser-moxi/retarget.py" "$here/dist/page.ll"
clang -target wasm64-unknown-unknown -Wno-override-module -O2 -c "$here/dist/page.portable.ll" -o "$here/dist/page.o"
"$lld_path" -flavor wasm -mwasm64 --no-entry --export=mount --export=render --export=widget_event \
    --export=__heap_base --allow-undefined --max-memory=67108864 "$here/dist/page.o" -o "$here/dist/page.wasm"

# Keep the ES module tree intact so the site can be served at any URL prefix.
site="$here/dist/site"
mkdir -p "$site/native/hosts/web-page" "$site/experiments/shared"
template="$host/index.html"
if [[ -f "$here/page.html" ]]; then
    template="$here/page.html"
fi
cp "$template" "$site/index.html"
cp "$here/dist/page.wasm" "$site/page.wasm"
cp "$host/mount.mjs" "$site/native/hosts/web-page/"
cp "$repo/native/hosts/"{moxi_web_host,moxi_web_view}.mjs "$site/native/hosts/"
cp "$repo/experiments/shared/"{compiler-imports,memory64,widget-import}.mjs "$site/experiments/shared/"
echo "Static site built in $site"
