#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
for style in blocks calls; do
    echo "$style"
    pixi run --locked mojo run -I ../../../src -I "$style" check.mojo
done
pixi run --locked mojo run -I ../../../src -I calls evaluation_check.mojo
