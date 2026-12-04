#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
work="${MOXI_D02_BUILD_DIR:-/tmp/moxi-d02}"
cd "$repo"
bash scripts/math/build.sh --target axis
exec "$work/axis_demo" "$@"
