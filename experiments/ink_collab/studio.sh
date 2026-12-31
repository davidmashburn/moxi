#!/usr/bin/env bash
stage_studio_modules() {
    local here work
    here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    work=$1
    # Keep the app's replica module at top level. Only the two local imports
    # in the disposable copy of session.mojo change.
    mkdir "$work/ink_review"
    : > "$work/ink_review/__init__.mojo"
    cp "$here/replica.mojo" "$here/policy.mojo" "$work/ink_review/"
    sed -e 's/^from policy import /from .policy import /' \
        -e 's/^from replica import /from .replica import /' \
        "$here/session.mojo" > "$work/ink_review/session.mojo"
    cp "$here/studio_fixture.mojo" "$here/studio_review.mojo" "$work/"
}
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then return; fi

set -euo pipefail
if [[ $# -gt 1 || ( $# -eq 1 && $1 != --host ) ]]; then
    echo "usage: studio.sh [--host]" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-studio.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
compile() {
    nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" "$@"
}
stage_studio_modules "$work"
# Tiny synchronous local implementation of the host document callbacks.
"${CC:-cc}" -std=c11 -x c -c -o "$work/host.o" - <<'C'
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>

static FILE *input;
static int32_t pending;
static intptr_t writes;
intptr_t studio_trial_writes(void) { return writes; }
static int append(const char *file, const void *src, int32_t n) {
    if (n <= 0 || n > 1000000) return 0;
    FILE *out = fopen(file, "ab");
    if (!out) return 0;
    int ok = fwrite(&n, sizeof n, 1, out) && fwrite(src, n, 1, out);
    return fclose(out) == 0 && ok;
}
int32_t moxi_host_drawing_write(intptr_t handle, const void *src, int32_t n) {
    return append(handle ? "copy.bin" : "drawing.bin", src, n);
}
int32_t moxi_host_recovery_admit(int32_t n, int32_t header) {
    return (n > 0 && n <= 1000000 && !header) ? 1 : -1;
}
int32_t moxi_host_recovery_write(const void *src, int32_t n) {
    ++writes;
    return append("drawing.bin", src, n);
}
void moxi_host_open_library(int64_t limit, int32_t restore, int32_t create) {
    input = fopen(getenv("INK_TRIAL_COPY") ? "copy.bin" : "drawing.bin", "rb");
}
int32_t moxi_host_recovery_next(void) {
    if (!input) return -2;
    if (pending) return pending;
    size_t n = fread(&pending, 1, sizeof pending, input);
    if (!n && feof(input)) { fclose(input); input = NULL; return 0; }
    return n == sizeof pending && pending > 0 ? pending : -2;
}
int32_t moxi_host_recovery_read(void *dst, int32_t n) {
    if (!input || n <= 0 || pending != n) return 0;
    pending = 0;
    return fread(dst, n, 1, input) == 1;
}
C
cp "$here/studio_test.mojo" "$work/trial.mojo"
compile -I "$root/examples/mobile/vector-editor" -I "$root/examples/mobile" \
    -I "$work" -I "${YMO_ROOT:-$root/../ymo}" -Xlinker "$work/host.o" "$work/trial.mojo" -o "$work/trial"
cd "$work"
unset INK_TRIAL_COPY
./trial edit
./trial replay
INK_TRIAL_COPY=1 ./trial copy
wc -c drawing.bin copy.bin
if [[ ${1:-} == --host ]]; then
    "$here/save_gate.sh" --emit > host.bin
    # Four native length-prefixed records, payload sizes 32, 88, 10 and 1.
    test "$(wc -c < host.bin)" -eq 147
    mv drawing.bin ordinary.bin
    head -c 128 host.bin > drawing.bin
    ./trial triangle
    head -c 142 host.bin > drawing.bin
    ./trial tint
    cp host.bin drawing.bin
    ./trial undone
fi
du -sk .
