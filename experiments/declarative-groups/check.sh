#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
generated=$(mktemp -d)
trap 'rm -rf "$generated"' EXIT

python3 -B data/check_compiler.py
pixi run --locked mojo run -I ../../src identity_check.mojo
pixi run --locked mojo run -I ../../src reorder_check.mojo

for format in calls xml; do
    mkdir "$generated/$format"
    python3 data/compile_view.py "data/group.$format" "$generated/$format/surface.mojo"
done
cmp "$generated/calls/surface.mojo" "$generated/xml/surface.mojo"

for style in calls blocks "$generated/calls" "$generated/xml"; do
    echo "$style"
    pixi run --locked mojo run -I ../../src -I "$style" check.mojo
done
