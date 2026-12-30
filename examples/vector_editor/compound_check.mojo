"""A path may have many loops but no artificial segment between them."""
from moxi_vector.contours import reverse_direction
from moxi_vector.corners import corners, CornerSpec, CornerStyle, ALL_CORNERS
from recovery import Recovery
import contour_wire as wire
from moxi_vector.gradient import Gradient
from moxi_vector.studio import CONTOUR_HISTORY
from std.sys import size_of
from moxi_vector.bezier import BezierHitState, bezier_hit, BezierKnot, BezierPath, encode_bezier, decode_bezier, _hash
from moxi_vector.svg_import import import_svg_path
from moxi_vector.studio import Studio, measure_curve
from moxi_vector.lasso import Lasso, select_lasso
from moxi_vector.pick import InkSweep, checked_mark_paint


def square(book: Studio, x: Float64, y: Float64, expected: UInt32) raises:
    var picked = checked_mark_paint(book,0,InkSweep(x,y,x,y,0))
    assert Bool(picked) == (expected != 0)
    if picked:
        assert picked.value() == expected
    var region = Lasso()
    assert region.append(x-0.2,y-0.2)
    assert region.append(x+0.2,y-0.2)
    assert region.append(x+0.2,y+0.2)
    assert region.append(x-0.2,y+0.2)
    var selected = select_lasso(book,region)
    assert len(selected.slots) == Int(expected != 0)


def malformed(source: String) raises:
    try:
        var path = import_svg_path(source,filled=True)
        _ = measure_curve(path,2,True)
    except:
        return
    raise Error("Accepted invalid compound")


def bad_frame(var data: List[UInt8], i: Int) raises:
    data[32+17*i] ^= 8
    var check = _hash(data,0,len(data))
    for j in range(8):
        data[24+j] = UInt8(check >> UInt64(8*j))
    try:
        _ = decode_bezier(data)
    except:
        return
    raise Error("Accepted invalid contour tag")


def reject(mut book: Studio, slot: Int, other: Int, command: Int) raises:
    var before = book.revision
    var redo = book.can_redo()
    try:
        wire.decode(book,wire.encode(slot,other,command))
    except:
        assert book.revision == before and book.can_redo() == redo
        return
    raise Error("Invalid topology change accepted")


def operations() raises:
    var book = Studio()
    var back = import_svg_path("M0 0H100V100H0Z")
    var front = import_svg_path("M0 0C20 -10 40 -10 60 0V60H0Z")
    var prior = front._knots.copy()
    var ramp = Gradient(0xCC9988FF,0,0,100,0)
    book.append_curve(back^,0x112233FA,4,0,filled=True,outline=0x22CC44FF,ramp=ramp)
    book.append_curve(front^,0x22CC44FF,3,0,filled=True)
    var slots: List[Int] = [0]
    assert book.move_marks(slots,500,-250)
    slots[0] = 1
    assert book.move_marks(slots,520,-230)
    var paint = book.path_paint(0)
    var journal = Recovery()
    journal.has_header = True
    reject(book,0,1,wire.COMPOUND)
    reject(book,0,0,wire.BREAK_APART)
    journal.apply(book,wire.encode(1,0,wire.FLIP_FRONT))
    assert book.visible_count() == 1 and book.path_paint(0) == paint
    assert book.curves[0].count() == 8
    assert book.curves[0]._knots[7].in_x == 40 and book.curves[0]._knots[7].in_y == 10
    square(book,550,-200,0)
    var ring = book.curves[0]._knots.copy()
    reject(book,0,8,wire.REVERSE_LOOP)
    reject(book,0,1,wire.BREAK_APART)
    assert book.reverse_loop(0,4) == 7
    square(book,550,-200,ramp.sample(paint.color,50,50))
    journal.apply(book,wire.encode(0,7,wire.REVERSE_LOOP))
    assert book.curves[0]._knots == ring
    book.undo()
    book.undo()
    book.undo()
    assert book.visible_count() == 2 and book.curves[1]._knots == prior
    assert book.path_paint(0) == paint
    book.redo()
    assert book.curves[0]._knots == ring
    journal.apply(book,wire.encode(0,0,wire.BREAK_APART))
    assert not book.can_redo() and book.visible_count() == 2
    assert book.path_paint(1) == paint and book.offset(1).x == 500
    assert book.marks[2].hidden and book.curves[1]._knots == prior
    book.undo()
    book.undo()
    assert book.curves[1]._knots == prior and not book.marks[1].hidden
    book.redo()
    book.redo()
    assert book.visible_count() == 2 and book.path_paint(1) == paint
    book.undo()
    _ = book.reverse_loop(0,0)
    assert len(book.curves) == 2 and len(book.gradients.rows) == 1 and not book.can_redo()


def stacked() raises:
    var book = Studio()
    var path = import_svg_path("M0 0H100V100H0Z m20 20V80H80V20Z M200 0H240V40H200Z")
    var ramp = Gradient(0xCC9988FF,0,0,100,0)
    book.append_curve(path^,0x112233FF,4,0,filled=True,outline=0x8899AAFF,ramp=ramp)
    book.append_curve(import_svg_path("M190 0H250V50H190Z"),0xDEADBEFF,3,0,filled=True)
    var slots: List[Int] = [0]
    assert book.move_marks(slots,500,-250)
    var samples = book.curve_samples_used
    var count = book.curve_knots_used
    var original = book.curves[0]._knots.copy()
    book.contour_cost = CONTOUR_HISTORY
    reject(book,0,0,wire.BREAK_APART)
    book.contour_cost = 0
    book.break_apart(0)
    for _ in range(3):
        assert book.visible_count() == 4 and book.marks[3].color == 0xDEADBEFF
        assert book.curve_knots_used == count and book.curve_samples_used == samples
        for i in range(3):
            assert book.path_paint(i) == book.path_paint(0)
            assert book.offset(i).x == 500 and book.offset(i).y == -250
        var area = Lasso()
        assert area.append(715,-235)
        assert area.append(725,-235)
        assert area.append(725,-225)
        assert area.append(715,-225)
        var result = select_lasso(book,area)
        assert len(result.slots) == 1 and result.slots[0] == 2
        book.undo()
        assert book.visible_count() == 2 and book.marks[1].color == 0xDEADBEFF
        assert book.curve_knots_used == count and book.curve_samples_used == samples
        assert book.curves[0]._knots == original
        book.redo()
    book.undo()
    _ = book.reverse_loop(0,0)
    assert len(book.curves) == 2 and len(book.gradients.rows) == 1


def parity() raises:
    assert size_of[BezierPath]() == 48
    for data in ["M0 0H100V100H0Z M20 20H80V80H20Z", "M50 0L80 100L0 35H100L20 100Z"]:
        var book = Studio()
        book.append_curve(import_svg_path(data,filled=True),0x113377FF,2,0,filled=True)
        var before = book.curves[0]._knots.copy()
        square(book,50,50,0x113377FF)
        assert bezier_hit(book.curves[0],50,50,filled=True) == BezierHitState.HIT
        reject(book,0,1,wire.FILL_RULE)
        var journal = Recovery()
        journal.has_header = True
        journal.apply(book,wire.encode(0,0,wire.FILL_RULE))
        assert book.curves[0].even_odd and book.curves[0]._knots == before
        square(book,50,50,0)
        square(book,50,10,0x113377FF)
        assert bezier_hit(book.curves[0],50,50,filled=True) == BezierHitState.MISS
        var restored = decode_bezier(encode_bezier(book.curves[0]))
        assert restored.even_odd and restored._knots == before and restored.closed
        book.undo()
        square(book,50,50,0x113377FF)
        book.redo()
        square(book,50,50,0)
        var paint = book.path_paint(0)
        paint.outline = 0xDDAA33FF
        book.set_path_paint(0,paint)
        assert book.curves[0].even_odd
        square(book,50,50,0)
        if book.curves[0].compound():
            square(book,20,50,paint.outline)
            _ = book.reverse_loop(0,5)
            square(book,50,50,0)
            book.break_apart(0)
            assert book.curves[0].even_odd and book.curves[1].even_odd
    var triple = Studio()
    var nested = import_svg_path("M0 0H100V100H0Z M20 20H80V80H20Z M40 40H60V60H40Z",filled=True)
    triple.append_curve(nested^,0x113377FF,2,0,filled=True)
    triple.toggle_fill_rule(0)
    square(triple,5,5,0x113377FF)
    square(triple,25,25,0)
    square(triple,50,50,0x113377FF)


def main() raises:
    parity()
    operations()
    stacked()
    assert size_of[BezierKnot]() == 56
    var source = String("M0 0H100V100H0Z m20 20V80H80V20Z M200 0H240V40H200Z")
    var path = import_svg_path(source,filled=True)
    var mixed = import_svg_path("M0 0H100V100H0Z M20 20C25 15 40 15 50 20V50Z")
    var before = mixed._knots.copy()
    reverse_direction(mixed)
    mixed.validate_loops()
    assert mixed._knots[2].loop == 3 and mixed._knots[6].loop == 4
    reverse_direction(mixed)
    assert mixed._knots == before
    var limited = 0
    var bevel = corners(path,CornerSpec(ALL_CORNERS,CornerStyle.BEVEL,2),limited,4096)
    bevel.validate_loops()
    assert bevel.count() == 24 and not limited
    for i in range(0,24,8):
        assert bevel.next_index(i+7) == i and bevel.previous_index(i) == i+7
    assert bezier_hit(bevel,10,50,filled=True) == BezierHitState.HIT
    assert bezier_hit(bevel,50,50,filled=True) == BezierHitState.MISS
    assert bezier_hit(bevel,150,15,filled=True) == BezierHitState.MISS
    assert bezier_hit(bevel,220,20,filled=True) == BezierHitState.HIT
    var frame = encode_bezier(path)
    assert len(frame) == 32+12*17
    bad_frame(frame.copy(),0)
    bad_frame(frame.copy(),11)
    var restored = decode_bezier(frame)
    assert restored.count() == 12 and restored.compound()
    for i in range(0,12,4):
        assert restored.next_index(i+3) == i
        assert restored.previous_index(i) == i+3
        var loop = restored.contour(i)
        assert loop.count() == 4 and loop.closed and not loop.compound()
    var book = Studio()
    book.append_curve(restored^,0x112233FF,6,0,filled=True,outline=0x225544FF)
    square(book,5,45,0x112233FF)
    square(book,18,45,0x225544FF)
    square(book,50,50,0)
    square(book,220,20,0x112233FF)
    square(book,150,10,0)
    var slots = List[Int](length=1,fill=0)
    assert book.move_marks(slots,500,-250)
    square(book,505,-205,0x112233FF)
    square(book,518,-205,0x225544FF)
    square(book,550,-200,0)
    square(book,720,-230,0x112233FF)
    square(book,650,-240,0)
    assert checked_mark_paint(book,0,InkSweep(530,-210,570,-210,7)).value() == 0x225544FF
    var nested = Studio()
    nested.append_curve(import_svg_path("M0 0H100V100H0Z M20 20H80V80H20Z"),
                        0x112233FF,1,0,filled=True)
    square(nested,50,50,0x112233FF)
    var border = Studio()
    border.append_curve(path^,0x112233FF,6,0)
    square(border,150,10,0)
    square(border,220,20,0)
    square(border,218,1,0x112233FF)
    malformed("M0 0H10V10Z M20 0H25V25")
    malformed("M0 0H10V10 M20 0H25V25Z")
    malformed("M0 0H10V10Z M20 0Z")
    malformed("M0 0H10V10Z M20 0H25H30Z")
    print("Compound loops, frame validation, translation, border, sweep and lasso passed")
