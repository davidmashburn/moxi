#!/usr/bin/env bash
# Instrument both sends before either receive in a disposable Duet module.
set -euo pipefail
cd "$(dirname "$0")/../.."
here=experiments/ink_collab
cost=0
yjs=0
for flag in "$@"; do
    case $flag in
        --cost) cost=1 ;;
        --yjs) yjs=1 ;;
        *) echo "Usage: $0 [--cost] [--yjs]" >&2; exit 2 ;;
    esac
done
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-duet-wire.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
python3 - "$here/duet.mojo" "$work/wire_model.mojo" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
for anchor, addition in (
    ("from marks import ROOT, Strokes", "from duet_wire_filter import baseline, MIRROR, DIFF\nfrom std.time import perf_counter_ns"),
    ("struct Duet(Movable):", """    var timed: Bool
    var elapsed: Int
    var size: Int
    var mode: Int
    var sent: List[List[UInt8]]"""),
    ("        self._serial = 0", """        self.timed = False
        self.elapsed = 0
        self.size = 0
        self.mode = DIFF
        self.sent = List[List[UInt8]]()"""),
    ("    def _prepare(mut self, artist: Int) raises -> List[UInt8]:", """        if self.mode != MIRROR and self.mode != DIFF:
            return baseline(self._artists[artist].strokes, self.mode)"""),
    ("        _advance(self._outgoing[artist], self._artists[artist].strokes._doc)", """        if self.mode == MIRROR:
            return self._outgoing[artist].encode_update()"""),
    ("    def _exchange(mut self) raises:", "        var started = Int(perf_counter_ns()) if self.timed else 0"),
    ("            var right = self._prepare(SECOND)", """            self.size = len(left) + len(right)
            if not self.timed:
                self.sent.append(left.copy())
                self.sent.append(right.copy())"""),
    ("            self._artists[SECOND].strokes.receive(left)", """            if self.timed:
                self.elapsed = Int(perf_counter_ns()) - started"""),
):
    if source.count(anchor + "\n") != 1:
        raise SystemExit("Review Duet's send boundary before running.")
    source = source.replace(anchor + "\n", anchor + "\n" + addition + "\n")
if source.count(".strokes.receive(") != 2:
    raise SystemExit("Review additional exchange paths.")
Path(sys.argv[2]).write_text(source)
PY
nice -n 19 "${MOJO:-mojo}" build -O1 -j 1 -D ASSERT=all -I src -I "${YMO_ROOT:-../ymo}" \
    -I "$here" -I "$work" "$here/duet_wire.mojo" -o "$work/check"
if [[ $yjs == 1 ]]; then
    mkdir "$work/frames"
    nice -n 19 "$work/check" "$work/frames"
    frames=("$work/frames/"*.bin)
    if [[ ${#frames[@]} != 160 ]]; then
        echo "Expected 20 frames per author and mode." >&2
        exit 1
    fi
    if [[ -z ${NODE_PATH:-} ]]; then
        npm install --offline --ignore-scripts --no-audit --no-fund --logs-max=0 \
            --prefix "$work" yjs@13.6.33
    fi
    cp "$here/check_duet_wire.cjs" "$work/"
    nice -n 19 node "$work/check_duet_wire.cjs" "$work/frames"
else
    nice -n 19 "$work/check"
fi
if [[ $cost == 0 ]]; then
    exit
fi
for fixture in small lines dots; do
    for mode in raw gc mirror diff; do
        if [[ $(uname -s) == Darwin ]]; then
            /usr/bin/time -l nice -n 19 "$work/check" "$fixture" "$mode" 2>"$work/resources" || {
                cat "$work/resources" >&2
                exit 1
            }
            grep 'maximum resident set size' "$work/resources" || true
        else
            nice -n 19 "$work/check" "$fixture" "$mode"
        fi
    done
done
