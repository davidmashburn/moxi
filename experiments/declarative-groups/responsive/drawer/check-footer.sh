#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
overlay=$(mktemp -d "${TMPDIR:-/tmp}/moxi-drawer-footer.XXXXXX")
trap 'rm -rf "$overlay"' EXIT
cp -R direct typed helper drawer_check.mojo desk.mojo "$overlay/"
patch -s -d "$overlay" -p1 < footer.patch
for style in direct typed helper; do
    echo "$style with byte counts"
    pixi run --locked mojo run -I ../../../../src -I ../.. -I .. \
        -I "$overlay/$style" "$overlay/drawer_check.mojo"
done
