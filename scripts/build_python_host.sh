#!/usr/bin/env bash
set -euo pipefail

# Use the same deployment target for AppKit and Mojo in the companion wheel.
export MACOSX_DEPLOYMENT_TARGET=15.0
output=dist/python-host
mkdir -p "$output"
clang -O3 -Wall -Wextra -Werror -fobjc-arc -fmodules \
    -c native/macos_window.m -o "$output/macos_window.o"
clang -O3 -Wall -Wextra -Werror \
    -c native/python_host_bootstrap.c -o "$output/python_host_bootstrap.o"
bash scripts/build_native_demo.sh --emit shared-lib -I src \
    -Xlinker "$output/python_host_bootstrap.o" \
    -Xlinker "$output/macos_window.o" -Xlinker -framework -Xlinker Cocoa \
    native/python_host.mojo -o "$output/_moxi_host.so"
