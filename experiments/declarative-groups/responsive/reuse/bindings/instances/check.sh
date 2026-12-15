#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
includes=(-I ../../../../../../src -I ../../.. -I ..)
case "${1:-headless}" in
    headless)
        for style in slot generation fresh; do
            echo "$style"
            expected=retire
            if [[ "$style" == slot ]]; then expected=reuse; fi
            pixi run --locked mojo run "${includes[@]}" -I "$style" instance_check.mojo "$expected"
        done
        ;;
    native)
        build=$(mktemp -d "${TMPDIR:-/tmp}/moxi-notebooks.XXXXXX")
        trap 'rm -rf "$build"' EXIT
        clang -O1 -Wall -Wextra -Werror -fobjc-arc -c ../../../../../../native/tests/macos_field_editor_probe.m -o "$build/probe.o"
        pixi run --locked mojo build "${includes[@]}" -I fresh \
            -Xlinker "$build/probe.o" -Xlinker -framework -Xlinker Cocoa \
            -Xlinker -framework -Xlinker QuartzCore instance_native.mojo -o "$build/check"
        "$build/check" "${@:2}"
        ;;
    *) echo "Usage: bash check.sh [headless | native [capture.png]]" >&2; exit 2 ;;
esac
