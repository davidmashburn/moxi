#!/usr/bin/env bash
# Opt-in macOS regression. Run with Mojo and the HarfBuzz check dependencies.
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
read -r -a cflags <<< "$(pkg-config --cflags harfbuzz freetype2 fontconfig)"
read -r -a libs <<< "$(pkg-config --libs harfbuzz freetype2 fontconfig)"
clang++ -std=c++17 "${cflags[@]}" -c native/harfbuzz_collection.cpp -o "$build/fonts.o"
clang -fobjc-arc -c tests/multi_caret_appkit.m -o "$build/appkit.o"
flags=()
for flag in "$build/fonts.o" "$build/appkit.o" -lc++ -framework Cocoa -framework CoreText "${libs[@]}"; do
    flags+=(-Xlinker "$flag")
done
mojo build -I src "${flags[@]}" tests/multi_caret_appkit.mojo -o "$build/test"
"$build/test"
