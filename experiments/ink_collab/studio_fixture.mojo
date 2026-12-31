"""Shared two-path Studio fixture and editable-record comparison."""

from std.testing import assert_equal, assert_true
from moxi_vector.studio import Studio, Mark, LayerStyle
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath
import base

comptime GOLD = UInt32(0xE69D237F)


def fixture(raised: Bool, tinted: Bool, moved: Bool) raises -> Studio:
    # Independent expected drawing in final paint order. Both fills start alike.
    var book = Studio()
    for i in range(2):
        var left = i == (1 if raised else 0)
        var x = Float64(10 if left else 110)
        var path = BezierPath()
        path.append_line(x, 10)
        path.append_line(x+45, 10)
        path.append_line(x+12, 45)
        path.set_closed(True)
        var rgba = UInt32(0x087F817F) if left and tinted else GOLD
        book.append_curve(path^, rgba, 3.25, 0, filled=True, outline=0x336699AA)
    var points: List[InkVertex] = [InkVertex(20,60,3), InkVertex(31,76,7)]
    book.append_mark(Mark(points^, 0x226699FF))
    assert_true(book.change_layer(1, LayerStyle(True,False,100)))
    var hidden: List[InkVertex] = [InkVertex(100,60,8), InkVertex(110,76,2)]
    book.append_mark(Mark(hidden^, 0x442222FF, 1))
    assert_true(book.change_layer(1, LayerStyle(False,True,57)))
    book.current_layer = 0
    if moved:
        assert_true(book.move_marks([2], 12.25, -3.5))
    return book^


def check(book: Studio, raised: Bool, tinted: Bool, moved: Bool, cursor: Int) raises:
    var expected = fixture(raised, tinted, moved)
    assert_equal(book.cursor, cursor)
    assert_equal(len(book.marks), 4)
    assert_true(base.manifest(book) == base.manifest(expected))
    var a = base.CopyCursor()
    var b = base.CopyCursor()
    a.slot = 0
    b.slot = 0
    while a.slot < len(book.marks):
        assert_true(a.next_block(book) == b.next_block(expected))
        assert_equal(a.slot, b.slot)
    assert_true(book.layers[1].style == LayerStyle(False,True,57))
    assert_equal(book.offset(2).x, Float64(12.25 if moved else 0.0))
    assert_equal(book.offset(2).y, Float64(-3.5 if moved else 0.0))
