#!/bin/sh
# Run in an activated nightly environment. Only this binary links the counter.
set -eu
cd "$(dirname "$0")/../.."
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) ;;
    *) echo "The allocation probe requires Apple silicon macOS." >&2; exit 1 ;;
esac
dir=experiments/event-replay
scratch=$(mktemp -d "$PWD/$dir/.measure.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' HUP INT TERM
mojo --version >&2
mojo build -I src --emit llvm "$dir/measure.mojo" -o "$scratch/measure.ll"
if ! grep -Fq 'declare noalias ptr @KGEN_CompilerRT_AlignedAlloc(i64 allocalign, i64)' "$scratch/measure.ll"; then
    echo "Unexpected allocation ABI. Review the counter before linking." >&2
    exit 1
fi
clang -Wall -Wextra -Werror -O2 -c "$dir/allocations.c" -o "$scratch/allocations.o"
mojo build -I src -Xlinker "$scratch/allocations.o" "$dir/measure.mojo" -o "$scratch/measure"
"$scratch/measure"
