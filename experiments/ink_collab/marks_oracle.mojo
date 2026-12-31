"""Actual ymo V1 updates for the offline Yjs stroke round trip."""

from std.sys import argv
from std.testing import assert_equal, assert_true
from moxi_vector.archive import encode_mark
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark, Studio
from ymo.binary import bytes_equal
from marks import Strokes


comptime EXPORT = "export"
comptime RESUME = "resume"


def _first() -> Mark:
    return Mark([InkVertex(-4.25, 8, 6), InkVertex(32, 32, 10),
                 InkVertex(55.125, 31.5, 14)], 0xFF007FFF)


def _second() -> Mark:
    return Mark([InkVertex(32, 4, 7.5), InkVertex(32, 57.5, 2.25)], 0x0080FFFF)


def _save(log: Strokes, path: String) raises:
    var wire = log.update()
    with open(path, "w") as file:
        file.write_bytes(wire[:])


def _load(mut log: Strokes, path: String) raises:
    with open(path, "r") as file:
        log.receive(file.read_bytes())


def _export() raises:
    var a = Strokes(41)
    var b = Strokes(72)
    a.append(_first())
    b.append(_second())
    _save(a, "a.bin")
    _save(b, "b.bin")
    a.receive(b.update())
    _save(a, "merged.bin")
    a.undo()
    _save(a, "undo.bin")
    a.redo()
    _save(a, "redo.bin")


@no_inline
def _resume() raises:
    var log = Strokes(103)
    _load(log, "redo.bin")
    _load(log, "tap.bin")
    _load(log, "tap.bin")
    _load(log, "undo.bin")
    log.undo()  # No inherited history.
    var book = log.project(Studio())
    assert_equal(len(book.marks), 3)
    var tap = Mark([InkVertex(-0.0, 300.125, 0.5625)], 0x7FFF00FF)
    assert_true(bytes_equal(encode_mark(book.marks[0]), encode_mark(_first())))
    assert_true(bytes_equal(encode_mark(book.marks[1]), encode_mark(_second())))
    assert_true(bytes_equal(encode_mark(book.marks[2]), encode_mark(tap)))
    assert_true(book.can_touch(2))
    assert_true(book.edit_point(2, 0, InkVertex(1, 2, 3)))
    _save(log, "roundtrip.bin")
    print("PASS fresh Studio, editable JS tap and 3 exact native mark frames")


def main() raises:
    var args = argv()
    if len(args) == 2 and args[1] == EXPORT:
        _export()
    elif len(args) == 2 and args[1] == RESUME:
        _resume()
    else:
        raise Error("Expected export or resume")
