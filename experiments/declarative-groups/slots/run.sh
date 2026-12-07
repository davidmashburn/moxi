#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
style=${1:?expected blocks or a .calls path}
scenario=${2:-baseline}
generated=$(mktemp -d "${TMPDIR:-/tmp}/moxi-slots.XXXXXX")
trap 'rm -rf "$generated"' EXIT
if [[ "$style" == *.calls ]]; then
    python3 -B compile_card.py "$style" "$generated/surface.mojo"
    style=$generated
fi
pixi run --locked mojo run -I ../../../src -I "$style" check.mojo "$scenario"
