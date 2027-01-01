"""Comparison paths for the staged trial only."""

from marks import ROOT, Strokes
from ymo.doc import Doc


comptime RAW = 0
comptime REBUILD = 1
comptime MIRROR = 2
comptime DIFF = 3


@no_inline
def baseline(strokes: Strokes, mode: Int) raises -> List[UInt8]:
    if mode == RAW:
        return strokes.update()
    if mode != REBUILD:
        raise Error("Unknown send path")
    var scratch = Doc(103, ROOT, "array")
    scratch.apply_update(strokes.update(), "peer")
    return scratch.encode_update()
