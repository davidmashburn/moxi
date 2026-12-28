"""Curved artwork keeps the author path and small query metadata only."""
from std.sys import argv
from std.testing import assert_true, assert_equal
from moxi_vector.shapes import shape_path, ShapeKind
from moxi_vector.studio import Studio, curve_samples
from moxi_vector.pick import InkSweep, checked_mark_hit
from moxi_vector.bezier import bezier_bounds
from moxi_vector.archive import encode_mark


def verify(document: Studio) raises:
    var knots = 0
    var samples = 0
    for slot in range(len(document.marks)):
        ref mark = document.marks[slot]
        var row = Int(mark.curve)
        assert_equal(row, slot)
        assert_equal(len(mark.points), 0)
        ref path = document.curves[row]
        var info = document.curve_info[row]
        var check = curve_samples(path, info.width)
        assert_equal(info.sample_count(), len(check))
        assert_true(bezier_bounds(path, 0 if mark.filled and not info.outline else info.width) == info.bounds)
        knots += path.count()
        samples += len(check)
    assert_equal(document.curve_knots_used, knots)
    assert_equal(document.curve_samples_used, samples)


def circle(mut document: Studio, i: Int) raises:
    var x = Float64(i%400)*96
    var y = Float64(i//400)*96
    var r = Float64(16+i%17)
    var path = shape_path(ShapeKind.ELLIPSE, x, y, x+2*r, y+2*r, ellipse_segments=4)
    document.append_curve(path^, UInt32(0x23456780+i%127), 0.75+Float64(i%7)/8, 0)


def main() raises:
    var doc = Studio()
    circle(doc, 0)
    assert_true(checked_mark_hit(doc, 0, InkSweep(0, 16, 0, 16, 1)))
    assert_true(not checked_mark_hit(doc, 0, InkSweep(16, 16, 16, 16, 1)))
    var rejected = False
    try:
        _ = encode_mark(doc.marks[0])
    except:
        rejected = True
    assert_true(rejected)
    var start = doc.curves[0].knot(0)
    var updated = start
    updated.out_y += 88
    assert_true(doc.edit_knot(0, 0, updated))
    verify(doc)
    assert_true(doc.split_segment(0, 0))
    verify(doc)
    var slots: List[Int] = [0]
    assert_true(doc.move_marks(slots, 16, 20))
    assert_equal(doc.bounds(0).x0, doc.curve_info[0].bounds.x0+16)
    for _ in range(4):
        doc.undo()
        verify(doc)
    for _ in range(4):
        doc.redo()
        verify(doc)
    for _ in range(4):
        doc.undo()
    circle(doc, 1)
    verify(doc)
    assert_equal(len(doc.curves), 1)
    assert_equal(len(doc.curve_info), 1)
    assert_true(not doc.can_redo())
    if len(argv()) == 2 and argv()[1] == "--large":
        var large = Studio()
        for i in range(100000):
            circle(large, i)
        assert_equal(large.curve_knots_used, 400000)
        assert_true(large.curve_samples_used > 1048576)
        assert_equal(len(large.marks[99999].points), 0)
        print("100k curves, author knots", large.curve_knots_used, "derived vertices avoided", large.curve_samples_used)
    print("PASS curve query storage, hit, split, translation, undo, redo and branch")
