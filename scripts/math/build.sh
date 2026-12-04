#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
work="${MOXI_D02_BUILD_DIR:-/tmp/moxi-d02}"
hb="${MOXI_HARFBUZZ_PREFIX:-/opt/homebrew/opt/harfbuzz}"
uncached=false
target=full
force=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --uncached)
      uncached=true
      shift
      ;;
    --target)
      target="${2:?missing target name}"
      shift 2
      ;;
    --force)
      force=true
      shift
      ;;
    *)
      echo "unknown build.sh option: $1" >&2
      exit 2
      ;;
  esac
done
case "$target" in
  axis) executables=(axis_demo) ;;
  workbench) executables=(workbench) ;;
  consumer) executables=(consumer) ;;
  full) executables=(workbench consumer axis_demo) ;;
  *)
    echo "unknown math build target: $target" >&2
    exit 2
    ;;
esac
# Keep direct build.sh, run scripts, checks, and overridden build directories on the
# same cache path. Only the cache driver invokes the uncached build.
if [[ "$uncached" != true ]]; then
  driver_args=(--target "$target")
  if [[ "$force" == true ]]; then
    driver_args+=(--force)
  fi
  exec python3 "$repo/scripts/math/build_cached.py" "${driver_args[@]}"
fi
mkdir -p "$work"
cd "$repo"
clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c native/macos_window.m -o "$work/window.o" > "$work/window-build.log" 2>&1
clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -I "$hb/include/harfbuzz" -c native/math/font.m -o "$work/font.o" > "$work/font-build.log" 2>&1
for name in "${executables[@]}"; do
  pixi run --frozen mojo build -I src "examples/math/$name.mojo" -Xlinker "$work/window.o" -Xlinker "$work/font.o" -Xlinker "$hb/lib/libharfbuzz.dylib" -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker CoreText -o "$work/$name" > "$work/$name-build.log" 2>&1
done
printf 'Built native math target %s (%s) in %s\n' "$target" "${executables[*]}" "$work"
