#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
# An existing identical environment can be reused without installing in this checkout.
manifest="${MOXI_PIXI_MANIFEST:-$repo/pixi.toml}"
app="${1:-all}"
case "$app" in all|fdg|counter) ;; *) echo "Usage: build.sh [all|fdg|counter] [output-dir]" >&2; exit 2;; esac
mkdir -p "${2:-$here/dist}"
out="$(cd "${2:-$here/dist}" && pwd)"
export MOXI_DIST="$out"
if [[ -n "${MOXI_TOOLCHAIN_BIN:-}" ]]; then
  mojo() { "$MOXI_TOOLCHAIN_BIN/mojo" "$@"; }
  lld_path="$MOXI_TOOLCHAIN_BIN/lld"
else
  mojo() { pixi run --locked --manifest-path "$manifest" mojo "$@"; }
  lld_path="$(dirname "$manifest")/.pixi/envs/default/bin/lld"
fi
mojo --version > "$out/toolchain.txt"
clang --version >> "$out/toolchain.txt"
"$lld_path" -flavor wasm --version >> "$out/toolchain.txt"
grep -q 'Mojo 1.1.0 (8189361e)' "$out/toolchain.txt" || { echo 'Unvalidated Mojo compiler'; exit 2; }
grep -q 'Apple clang version 21.0.0 (clang-2100.3.34.2)' "$out/toolchain.txt" || { echo 'Unvalidated Clang compiler'; exit 2; }
grep -q '^LLD 24.0.0$' "$out/toolchain.txt" || { echo 'Unvalidated Wasm linker'; exit 2; }
mojo build --print-supported-targets > "$out/targets.txt" 2>&1
set +e
mojo build "$here/target.mojo" --target-triple wasm64-unknown-unknown -o "$out/direct.wasm" > "$out/direct-target.log" 2>&1
direct_status=$?
set -e
printf '%s\n' "$direct_status" > "$out/direct-target.status"
build_app() {
  local adapter="$1" name="$2"
  shift 2
  local sources=("$here/browser.mojo")
  local includes=(-I "$here" -I "$here/$adapter")
  # Mojo emits @export only from the entry module.
  if [[ "$adapter" == fdg ]]; then
    sources+=("$here/fdg/exports.mojo")
    includes+=(-I "$repo/src" -I "$repo/examples/fdg/src")
  else
    includes=("${counter_includes[@]}" "${includes[@]}")
  fi
  cat "${sources[@]}" > "$out/$name-entry.mojo"
  mojo build "$out/$name-entry.mojo" "${includes[@]}" --emit llvm -o "$out/$name.ll"
  python3 "$repo/native/hosts/web-shared/retarget.py" "$out/$name.ll"
  clang -target wasm64-unknown-unknown -Wno-override-module -c -O2 "$out/$name.portable.ll" -o "$out/$name.o"
  "$lld_path" -flavor wasm -mwasm64 --no-entry --export=moxi_create --export=moxi_destroy --export=moxi_event \
    --export=moxi_resize --export=moxi_render --export=moxi_status --export=moxi_abi_version --export=moxi_capabilities \
    --export=__heap_base --allow-undefined --max-memory=67108864 "$@" "$out/$name.o" -o "$out/$name.wasm"
}
if [[ "$app" != fdg ]]; then
  # Shadow only the teaching model for an isolated authoring exercise.
  # Use the same module path and input for the native oracle and Wasm build.
  counter_includes=(-I "$repo/src")
  if [[ -n "${MOXI_COUNTER_MODEL:-}" ]]; then
    model_root="$out/counter-source"
    mkdir -p "$model_root/moxi_demo/authoring_examples"
    touch "$model_root/moxi_demo/__init__.mojo" "$model_root/moxi_demo/authoring_examples/__init__.mojo"
    cp "$MOXI_COUNTER_MODEL" "$model_root/moxi_demo/authoring_examples/counter.mojo"
    counter_includes=(-I "$model_root" -I "$repo/src")
  fi
  build_app counter counter
  mojo run "${counter_includes[@]}" "$here/counter/native.mojo" > "$out/counter-native.txt"
  node "$here/counter-check.mjs" > "$out/counter-check.json"
fi
if [[ "$app" != counter ]]; then
  build_app fdg browser --export=moxi_set_graph_tools --export=moxi_inspect
  mojo run -I "$repo/src" -I "$repo/examples/fdg/src" "$here/native.mojo" "$out" > "$out/native.txt"
fi
python3 "$here/test_retarget.py"
clang -target wasm64-unknown-unknown -Wno-override-module -c -O2 "$out/runtime-test.ll" -o "$out/runtime-test.o"
"$lld_path" -flavor wasm -mwasm64 --no-entry --export=moxi_table --export=moxi_float32 --export=moxi_min_f32 --export=moxi_max_f32 --export=moxi_min_f64 --export=moxi_max_f64 --export=moxi_multiply --export=moxi_exit --export=moxi_fail --export=__heap_base --allow-undefined --max-memory=67108864 "$out/runtime-test.o" -o "$out/runtime-test.wasm"
node "$here/runtime-check.mjs" > "$out/runtime-check.json"
if [[ "$app" != counter ]]; then
  node "$here/check.mjs" > "$out/check.json"
  cat "$out/check.json"
fi
