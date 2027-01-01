"""Trial only. Duet has exactly two fixed writers, neither of them 103."""

from marks import ROOT, Strokes
from ymo.binary import bytes_equal
from ymo.doc import Doc


comptime RAW = 0
comptime REBUILD = 1
comptime MIRROR = 2
comptime MISMATCH = "Outgoing replica has different clocks"


struct Outbound(Movable):
    # One per artist and opening. Never used as a writer or a receiver of
    # peer packets. No UndoManager holds on to the contents of deleted items.
    var _doc: Doc

    def __init__(out self) raises:
        self._doc = Doc(103, ROOT, "array")

    @no_inline
    def send(mut self, strokes: Strokes, mode: Int) raises -> List[UInt8]:
        if mode == RAW:
            return strokes.update()
        if mode == REBUILD:
            var scratch = Doc(103, ROOT, "array")
            scratch.apply_update(strokes.update(), "peer")
            return scratch.encode_update()
        if mode != MIRROR:
            raise Error("Unknown send path")
        # Even identical state vectors can conceal a new deletion.
        var delta = strokes._doc.encode_diff(self._doc.encode_state_vector())
        self._doc.apply_update(delta, "peer")
        if not bytes_equal(self._doc.encode_state_vector(), strokes._doc.encode_state_vector()):
            raise Error(MISMATCH)
        return self._doc.encode_update()
