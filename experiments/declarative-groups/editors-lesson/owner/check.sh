#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
src=../../../../src
cp -R "$src/moxi" "$build/"
patch -s -d "$build/moxi/authoring" -p1 < runtime.patch
patch -s -d "$build/moxi/authoring" -p1 < composition.patch
cp ../../keyed_scope.mojo "$build/"
patch -s "$build/moxi/authoring/scope.mojo" < keyed_scope.patch
cp ../follow-up/starter/editors.mojo ../../blocks/surface.mojo ../../trial.mojo "$build/"
patch -s -d "$build" -p1 < ../lesson.patch
patch -s -d "$build" -p1 < ../entry/editors.patch
sed -i.bak '/keyed_entry/ s/(ui, self, NoneType(), key=/(ui, key=/' "$build/editors.mojo"
patch -s -d "$build" -p1 < surface.patch
patch -s -d "$build" -p1 < trial.patch
cp projection.mojo collision.mojo ../../check.mojo ../lesson_check.mojo ../entry/context_check.mojo "$build/"
mojo=(pixi run --locked mojo)
includes=(-I "$build" -I "$src")
"${mojo[@]}" run "${includes[@]}" "$build/lesson_check.mojo"
"${mojo[@]}" run "${includes[@]}" "$build/check.mojo"
"${mojo[@]}" run "${includes[@]}" "$build/context_check.mojo"
"${mojo[@]}" run "${includes[@]}" "$build/collision.mojo"
sed -i.bak 's/(ui, key=group.pinned_key)/(ui, Group("Other"), key=group.pinned_key)/' "$build/surface.mojo"
if "${mojo[@]}" build "${includes[@]}" "$build/context_check.mojo" -o "$build/wrong" > "$build/error" 2>&1; then
    echo 'wrong owner compiled' >&2
    exit 1
fi
grep -F "error: invalid call to 'keyed_entry': unexpected argument" "$build/error"
