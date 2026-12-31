#!/usr/bin/env bash
set -euo pipefail
host="$(cd "$(dirname "$0")" && pwd)"
here="$(cd "${1:?pass an app directory containing app.mojo}" && pwd)"
repo="$(cd "$host/../../.." && pwd)"
# An existing identical environment can be reused without installing in this checkout.
manifest="${MOXI_PIXI_MANIFEST:-$repo/pixi.toml}"
out="${2:-$here/dist}"
mkdir -p "$out"
mojo() { pixi run --manifest-path "$manifest" mojo "$@"; }
mojo --version > "$out/toolchain.txt"
clang --version >> "$out/toolchain.txt"
lld_path="$(dirname "$manifest")/.pixi/envs/default/bin/lld"
"$lld_path" -flavor wasm --version >> "$out/toolchain.txt"
grep -q 'Mojo 1.1.0 (8189361e)' "$out/toolchain.txt" || { echo 'Unvalidated Mojo compiler'; exit 2; }
grep -q 'Apple clang version 21.0.0 (clang-2100.3.34.2)' "$out/toolchain.txt" || { echo 'Unvalidated Clang compiler'; exit 2; }
grep -q '^LLD 24.0.0$' "$out/toolchain.txt" || { echo 'Unvalidated Wasm linker'; exit 2; }
mojo build "$host/browser.mojo" -I "$here" -I "$repo/src" -I "$repo/native/hosts/web-shared" --emit llvm -o "$out/page.ll"
python3 "$repo/native/hosts/web-shared/retarget.py" "$out/page.ll"
clang -target wasm64-unknown-unknown -Wno-override-module -O2 -c "$out/page.portable.ll" -o "$out/page.o"
"$lld_path" -flavor wasm -mwasm64 --no-entry --export=mount --export=render --export=widget_event \
    --export=save_state --export=restore_state --export=__heap_base --allow-undefined --max-memory=67108864 "$out/page.o" -o "$out/page.wasm"

# Keep the ES module tree intact so the site can be served at any URL prefix.
site="$out/site"
mkdir -p "$site/native/hosts/web-page" "$site/native/hosts/web-shared"
template="$host/index.html"
if [[ -f "$here/page.html" ]]; then
    template="$here/page.html"
fi
cp "$template" "$site/index.html"
cp "$out/page.wasm" "$site/page.wasm"
cp "$host/mount.mjs" "$site/native/hosts/web-page/"
cp "$repo/native/hosts/"{moxi_web_host,moxi_web_view}.mjs "$site/native/hosts/"
cp "$repo/native/hosts/web-shared/"{compiler-imports,memory64,widget-import}.mjs "$site/native/hosts/web-shared/"
echo "Static site built in $site"
