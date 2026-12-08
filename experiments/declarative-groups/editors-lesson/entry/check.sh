#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build=$(mktemp -d "${TMPDIR:-/tmp}/moxi-entry.XXXXXX")
trap 'rm -rf "$build"' EXIT
cp ../../../../src/moxi_demo/authoring_examples/editors.mojo ../../blocks/surface.mojo "$build/"
patch -s -d "$build" -p1 < ../lesson.patch
patch -s -d "$build" -p1 < editors.patch
patch -s -d "$build" -p1 < surface.patch
includes=(-I ../../../../src -I . -I "$build" -I ../.. -I ..)
mojo=(pixi run --locked mojo)
case "${1:-headless}" in
    headless)
        "${mojo[@]}" run "${includes[@]}" ../lesson_check.mojo
        "${mojo[@]}" run "${includes[@]}" ../../check.mojo
        "${mojo[@]}" run "${includes[@]}" context_check.mojo
        ;;
    mistake)
        sed -i.bak 's/key=self.pinned.value()/key=self.editors.entries[0].key/' "$build/editors.mojo"
        "${mojo[@]}" build "${includes[@]}" ../lesson_check.mojo -o "$build/wrong"
        if "$build/wrong" > "$build/result" 2>&1; then
            echo "Wrong selector passed unexpectedly" >&2
            exit 1
        fi
        grep -F 'pending pin edit rejected' "$build/result"
        "${mojo[@]}" run "${includes[@]}" wrong_selector.mojo
        sed 's/key=self.pinned.value()/key=self.pinned.value(), write_key=self.editors.entries[0].key/' \
            "$build/editors.mojo.bak" > "$build/editors.mojo"
        if "${mojo[@]}" build "${includes[@]}" ../lesson_check.mojo -o "$build/split" > "$build/compile" 2>&1; then
            echo "Independent write key compiled unexpectedly" >&2
            exit 1
        fi
        grep -E 'error:.*write_key' "$build/compile"
        ;;
    owner)
        sed -i.bak 's/(ui, group, document, key=group.pinned_key)/(ui, Group("Other"), document, key=group.pinned_key)/' "$build/surface.mojo"
        "${mojo[@]}" run "${includes[@]}" wrong_owner.mojo
        ;;
    native)
        clang -O1 -Wall -Wextra -Werror -fobjc-arc -c ../../responsive/native_probe.m -o "$build/probe.o"
        "${mojo[@]}" build "${includes[@]}" -Xlinker "$build/probe.o" -Xlinker -framework -Xlinker Cocoa \
            -Xlinker -framework -Xlinker QuartzCore ../lesson_native.mojo -o "$build/native"
        "$build/native" "${@:2}"
        ;;
    *) exit 2 ;;
esac
