#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
for style in direct typed helper; do
    echo "$style"
    pixi run --locked mojo run -I ../../../../src -I ../.. -I .. -I "$style" drawer_check.mojo
done
