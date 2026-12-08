#!/usr/bin/env bash
set -euo pipefail
candidate=${1:?pass the path to the participant editors.mojo}
mode=${2:-baseline}
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
cp "$candidate" "$build/editors.mojo"
cd "$(dirname "$0")"
root=../../../..
case "$mode" in
    baseline)
        cp "$root"/examples/authoring/{check,counter,shared}.mojo "$build/"
        main=check
        ;;
    target)
        cp ../lesson_check.mojo target.mojo "$build/"
        main=target
        ;;
    *) echo 'choose baseline or target' >&2; exit 2 ;;
esac
pixi run --locked mojo run -I "$root/src" "$build/$main.mojo"
