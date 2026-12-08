#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build=$(mktemp -d "${TMPDIR:-/tmp}/moxi-lesson.XXXXXX")
trap 'rm -rf "$build"' EXIT
cp ../../../examples/authoring/{check,counter,shared}.mojo "$build/"
cp follow-up/starter/editors.mojo "$build/"
includes=(-I ../../../src -I .. -I "$build")
mojo=(pixi run --locked mojo)
if [[ ${1:-headless} == headless ]]; then
    "${mojo[@]}" run "${includes[@]}" "$build/check.mojo"
fi
case "${1:-headless}" in
    headless|native) cp ../../../src/moxi_demo/authoring_examples/editors.mojo "$build/editors.mojo" ;;
    *) patch -s -d "$build" -p1 < lesson.patch ;;
esac
case "${1:-headless}" in
    headless)
        "${mojo[@]}" run "${includes[@]}" "$build/check.mojo"
        "${mojo[@]}" run "${includes[@]}" lesson_check.mojo
        ;;
    mistake)
        sed -i.bak 's/self.editors.route(context, key, action)/self.editors.route(context, self.editors.entries[0].key, action)/' "$build/editors.mojo"
        "${mojo[@]}" build "${includes[@]}" lesson_check.mojo -o "$build/mistake"
        if "$build/mistake" > "$build/result" 2>&1; then
            echo "Wrong-route mutation passed unexpectedly" >&2
            exit 1
        fi
        grep -F 'pin edited the wrong draft' "$build/result"
        ;;
    conditional)
        # Move Clear below the input, where it has no following sibling.
        python3 - "$build/editors.mojo" <<'PYTHON'
from pathlib import Path
import sys

path = Path(sys.argv[1])
before = '''        if self.draft:
            with KeyedScope(ui, "clear"):
                ui.button("Clear draft", Self.clear)
        ui.text_input("Draft", self.draft, Self.change)'''
after = '''        ui.text_input("Draft", self.draft, Self.change)
        if self.draft:
            ui.button("Clear draft", Self.clear)'''
source = path.read_text()
assert source.count(before) == 1
path.write_text(source.replace(before, after))
PYTHON
        "${mojo[@]}" run "${includes[@]}" lesson_check.mojo
        ;;
    native)
        clang -O1 -Wall -Wextra -Werror -fobjc-arc -c ../responsive/native_probe.m -o "$build/probe.o"
        "${mojo[@]}" build "${includes[@]}" -Xlinker "$build/probe.o" -Xlinker -framework -Xlinker Cocoa \
            -Xlinker -framework -Xlinker QuartzCore lesson_native.mojo -o "$build/native"
        "$build/native" "${@:2}"
        ;;
    *) exit 2 ;;
esac
