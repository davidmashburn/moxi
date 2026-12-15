#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build=$(mktemp -d "${TMPDIR:-/tmp}/moxi-transfer.XXXXXX")
trap 'rm -rf "$build"' EXIT
includes=(-I ../../../../../../src -I ../../.. -I .. -I ../instances -I ../instances/fresh)
case "${1:-headless}" in
    headless)
        pixi run --locked mojo build "${includes[@]}" transfer_check.mojo -o "$build/check"
        "$build/check" save "$build/bookmark"
        "$build/check" restore "$build/bookmark"
        ;;
    native)
        clang -O1 -Wall -Wextra -Werror -fobjc-arc -c ../../../../../../native/tests/macos_field_editor_probe.m -o "$build/probe.o"
        clang -O1 -Wall -Wextra -Werror -fobjc-arc -fmodules -c ../../../../../../native/macos_text.m -o "$build/text.o"
        pixi run --locked mojo build "${includes[@]}" -Xlinker "$build/probe.o" -Xlinker "$build/text.o" -Xlinker -framework -Xlinker CoreText \
            -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker QuartzCore native.mojo -o "$build/check"
        "$build/check" "${@:2}"
        ;;
    *) echo "Usage: bash check.sh [headless | native [capture.png]]" >&2; exit 2 ;;
esac
