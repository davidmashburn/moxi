#!/usr/bin/env bash
# Exercise the unsupported desktop path without a native SDK or desktop objects.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
flags=(-I src -D MOXI_PORTABLE_HOST=1)
mojo build "${flags[@]}" tests/desktop_capabilities.mojo -o "$work/hosted"
"$work/hosted"
mojo build "${flags[@]}" -D MOXI_CANVAS_HOST=1 tests/desktop_capabilities.mojo -o "$work/canvas"
"$work/canvas"

reject() {
    local service=$1 flag=$2 module=${3:-moxi.desktop}
    cat >"$work/unsupported.mojo" <<MOJO
from $module import $service
def main():
    _ = $service()
MOJO
    if mojo build "${flags[@]}" --emit object "$work/unsupported.mojo" \
        -o "$work/probe.o" >"$work/build.log" 2>&1; then
        echo "Unexpectedly compiled $service" >&2
        exit 1
    fi
    grep -Fq "Selected host does not provide $flag" "$work/build.log" || {
        cat "$work/build.log" >&2
        exit 1
    }
}
reject DesktopWindowInstance HAS_WINDOW_INSTANCES
reject MacOSFileWatcher HAS_DESKTOP_DEVELOPMENT moxi.macos
for service in DesktopLiveEditor DesktopLiveScript DesktopDemoRunner; do
    reject "$service" HAS_DESKTOP_DEVELOPMENT
done
for service in AcceleratedRenderer AcceleratedCanvasPainter AcceleratedWindow; do
    reject "$service" HAS_ACCELERATED_WINDOW
done
# An AppKit build can omit either optional object independently.
if [[ $(uname -s) == Darwin ]]; then
    flags=(-I src -D MOXI_DESKTOP_METAL=0)
    reject AcceleratedWindow HAS_ACCELERATED_WINDOW
    flags=(-I src)
    reject DesktopLiveEditor HAS_DESKTOP_DEVELOPMENT
    clang -fobjc-arc -fmodules -c native/macos_window.m -o "$work/window.o"
    nm -g "$work/window.o" > "$work/symbols"
    if grep -E ' _moxi_(dev_|demo_)' "$work/symbols"; then
        echo "Development tools leaked into the default window object" >&2
        exit 1
    fi
elif [[ $(uname -s) == Linux ]]; then
    mojo run -I src tests/desktop_capabilities.mojo
fi
echo "Unsupported desktop constructors rejected before linking"
