#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
pixi run --locked mojo run -I src -I experiments/declarative-groups/responsive experiments/declarative-groups/responsive/check.mojo "$@"
