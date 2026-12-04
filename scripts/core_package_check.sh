#!/usr/bin/env bash
# Build and consume core outside the checkout, with no sibling source packages.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/moxi-core-package.XXXXXX")"
trap 'rm -rf "$work"' EXIT

mkdir "$work/source" "$work/lib" "$work/consumer"
cp -R "$repo/src/moxi" "$work/source/"
cp "$repo/tests/counter.mojo" "$work/consumer/main.mojo"
(
    cd "$work/source"
    mojo precompile moxi -o "$work/lib/moxi.mojoc"
)
(
    cd "$work/consumer"
    mojo run -I "$work/lib" main.mojo
)
