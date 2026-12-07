#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
for style in blocks calls; do
    echo "$style"
    pixi run --locked mojo run -I ../../../src -I .. -I "$style" check.mojo
done
pixi run --locked mojo run -I ../../../src -I .. -I calls evaluation_check.mojo
pixi run --locked mojo run -I ../../../src -I .. -I blocks scope_check.mojo
pixi run --locked mojo run -I ../../../src -I .. placement_check.mojo
