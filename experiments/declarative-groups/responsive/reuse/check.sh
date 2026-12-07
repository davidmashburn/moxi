#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
for style in plain slots; do
    echo "$style"
    surfaces=(-I "$style")
    if [[ "$style" == plain ]]; then
        surfaces+=(-I ../drawer/typed)
    fi
    pixi run --locked mojo run -I ../../../../src -I ../.. -I .. -I ../drawer \
        "${surfaces[@]}" review_check.mojo
done
