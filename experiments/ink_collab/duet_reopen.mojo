"""Check four native replay saves, then edit and round-trip each through Ink."""

from std.os.path import exists
from std.sys import argv
from std.testing import assert_equal, assert_true
from moxi_vector.drawing_svg import DrawingSvgDecoder
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, LayerStyle
from duet import SIDE, CORAL, VIOLET
from duet_sample import wing, body
from duet_view import PAPER_X, PAPER_Y, PANE_STRIDE, BRUSH_WIDTH
from duet_export import _encode
from duet_export_test import _reopen
from moth import SvgSource


def _gesture(sample: Mark, x: Float32, mirror: Bool = False) -> Mark:
    # Match the replay's window coordinates and the four-pixel threshold
    # in native/macos_window.m. Only the first body drag falls below it.
    var points = List[InkVertex]()
    var y = Float32(PAPER_Y)
    for i in range(len(sample.points)):
        var p = sample.points[i]
        var px = Float64((x + Float32(p.x)) - x)
        var py = Float64((y + Float32(p.y)) - y)
        if len(points) == 1 and i + 1 < len(sample.points):
            var dx = px - points[0].x
            var dy = py - points[0].y
            if dx*dx + dy*dy < 4*4:
                continue
        points.append(InkVertex(px, py, p.width))
    if mirror:
        for i in range(len(points)):
            points[i].x = SIDE - points[i].x
    return Mark(points^, UInt32(CORAL) if mirror else sample.color, 1)


@no_inline
def _verify(path: String, scratch: String, dot: Bool, approved: Bool) raises:
    var expected = Studio()
    assert_true(expected.change_layer(1, LayerStyle(True, False, 100)))
    expected.append_mark(_gesture(wing(BRUSH_WIDTH), PAPER_X))
    expected.append_mark(_gesture(body(BRUSH_WIDTH), PAPER_X + PANE_STRIDE))
    if dot:
        expected.append_mark(Mark([InkVertex(200, 137, BRUSH_WIDTH)], UInt32(VIOLET), 1))
    if approved:
        expected.append_mark(_gesture(wing(BRUSH_WIDTH), PAPER_X, True))

    var original: String
    with open(path, "r") as f:
        original = f.read()
    # Compare the full visible SVG and its editable payload, including
    # exact point order and the absence of any private or undone marks.
    assert_true(original == _encode(expected))
    var reader = DrawingSvgDecoder[SvgSource](SvgSource(original, 0))
    while not reader.advance(4096, 4096):
        pass
    var doc = reader.take()
    assert_equal(doc.width, Float64(SIDE))
    assert_equal(doc.height, Float64(SIDE))
    ref book = doc.studio
    assert_equal(len(book.history), 0)
    assert_true(_encode(book) == original)
    for i in range(len(book.marks)):
        ref points = expected.marks[i].points
        var j = len(points) // 2
        var p = points[j]
        var moved = InkVertex(p.x + 0.25, p.y - 0.5, p.width)
        points[j] = moved
        assert_true(book.edit_point(i, j, moved))
    var edited = _encode(book)
    assert_true(edited != original and edited == _encode(expected))
    # Only this disposable file is written. Recheck all marks after the
    # second read, including a further edit and Undo on each stroke.
    _reopen(scratch, edited, book)


def main() raises:
    var args = argv()
    if len(args) != 3:
        raise Error("Expected a Duet replay directory and a disposable output file")
    var root = String(args[1])
    var scratch = String(args[2])
    if exists(scratch):
        raise Error("Expected a new scratch file")
    _verify(root + "/save-0-A.ink.svg", scratch, False, False)
    _verify(root + "/save-1-B.ink.svg", scratch, True, True)
    _verify(root + "/save-2-A.ink.svg", scratch, True, False)
    _verify(root + "/save-3-B.ink.svg", scratch, False, True)
    print("PASS four native saves, 12 edited marks, exact SVG and editable geometry")
