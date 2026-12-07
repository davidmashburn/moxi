#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
trial="$PWD/experiments/declarative-groups/live-toolbar"
export PYTHONPATH="$trial${PYTHONPATH:+:$PYTHONPATH}"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
python3 -B "$trial/check_loader.py"
pixi run --locked mojo run -I src -I "$trial" "$trial/check.mojo" "$scratch/toolbar.calls"
