"""Construction oracles for round, beveled, clipped and mixed corners."""
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.studio import Studio, MAX_PATH_KNOTS, CONTOUR_HISTORY
from moxi_vector.corners import CornerStyle, CornerSpec, ALL_CORNERS, corners, trimmed, corner_grip
from recovery import Recovery
import corner_wire


def reject(mut book: Studio, var data: List[UInt8]) raises:
    var revision = book.revision
    var redo = book.can_redo()
    var failed = False
    var cold = Recovery()
    cold.has_header = True
    try:
        cold.apply(book,data^)
    except:
        failed = True
    assert failed and book.revision == revision and book.can_redo() == redo


def main() raises:
    var p = BezierPath()
    p.append_line(0,0)
    p.append_line(200,0)
    p.append_line(200,100)
    p.append_line(0,100)
    p.set_closed(True)
    var g = corner_grip(p,0).value()
    assert g.hit(28,28,16,1) and not g.hit(0,0,16,1)
    assert g.hit(20,20,16,2) and g.adjust(16,20,20) == 44
    assert g.adjust(16,50,-50) == 16 and g.adjust(16,-50,-50) == 1
    assert g.adjust(96,100,100) == 128
    var reflex = BezierPath()
    reflex.append_line(0,0)
    reflex.append_line(100,0)
    reflex.append_line(100,50)
    reflex.append_line(150,50)
    reflex.append_line(150,100)
    reflex.append_line(0,100)
    reflex.set_closed(True)
    var concave = corner_grip(reflex,2).value()
    assert concave.nx > 0 and concave.ny < 0
    var clipped_count = 0
    var notch = corners(reflex,CornerSpec(2,CornerStyle.INVERTED,100),clipped_count,7)
    assert notch.count() == 7 and clipped_count == 1
    assert notch._knots[2].out_x > 100 and notch._knots[3].in_y < 50
    var limited = 0
    var spec = CornerSpec(ALL_CORNERS,CornerStyle.ROUND,20)
    var rounded = corners(p,spec,limited,MAX_PATH_KNOTS)
    assert rounded.closed and rounded.count() == 8 and limited == 0
    var start = rounded._knots[0]
    var stop = rounded._knots[1]
    assert start.x == 0 and start.y == 20 and stop.x == 20 and stop.y == 0
    assert start.outgoing == BezierKind.CUBIC and stop.outgoing == BezierKind.LINE
    assert abs(start.out_y-8.95430500338413) < 1e-11 and start.out_x == 0
    assert abs(stop.in_x-start.out_y) < 1e-12 and stop.in_y == 0
    for i in range(101):
        var pt = rounded._segment(0).at(Float64(i)/100)
        assert abs((20-pt.x)**2+(20-pt.y)**2-400) < 0.22
    var inverted = CornerSpec(ALL_CORNERS,CornerStyle.INVERTED,20)
    var scoop = corners(p,inverted,limited,MAX_PATH_KNOTS)
    assert scoop.count() == 8 and scoop._knots[0].out_y == 20
    for j in range(101):
        var pt = scoop._segment(0).at(Float64(j)/100)
        assert abs(pt.x**2+pt.y**2-400) < 0.22
    var compound = BezierPath()
    for row in range(2):
        var first = compound.count()
        for k in p._knots:
            compound.append_line(k.x+Float64(row)*300,k.y)
        compound.close_loop(first)
    compound.closed = True
    compound.even_odd = True
    var notches = corners(compound,inverted,limited,MAX_PATH_KNOTS)
    notches.validate_loops()
    assert notches.count() == 16 and notches.even_odd and notches.closed
    assert notches.next_index(7) == 0 and notches.next_index(15) == 8
    for j in range(8):
        assert notches.knot(j).x == scoop.knot(j).x and notches.knot(j).y == scoop.knot(j).y
        assert notches.knot(j+8).x == 300+scoop.knot(j).x
    var pair = Studio()
    pair.append_curve(compound^,0x224466FF,4,0,filled=True)
    var first_inner = CornerSpec(4,CornerStyle.INVERTED,20)
    corner_wire.decode(pair,corner_wire.encode(0,first_inner))
    assert pair.curves[0].count() == 9 and pair.curves[0].next_index(8) == 4
    assert pair.curves[0].knot(4).x == 300 and pair.curves[0].knot(4).y == 20
    pair.undo()
    assert pair.curves[0].count() == 8
    pair.redo()
    assert pair.curves[0].knot(4).out_y == 20
    var clipped = corners(p,CornerSpec(ALL_CORNERS,CornerStyle.BEVEL,100),limited,8)
    assert clipped.count() == 8 and limited == 4
    assert clipped._knots[0].y == 49 and clipped._knots[7].y == 51
    for k in clipped._knots:
        assert k.outgoing == BezierKind.LINE
    var failed = False
    try:
        _ = corners(p,spec,limited,7)
    except:
        failed = True
    assert failed and p.count() == 4

    var mixed = BezierPath()
    mixed.append_line(0,0)
    mixed.append_cubic(20,50,80,50,100,0)
    mixed.append_line(100,50)
    mixed.append_line(200,50)
    mixed.append_line(100,51)
    mixed.append_line(100,51)
    mixed.append_line(100,100)
    var curved = corners(mixed,spec,limited,MAX_PATH_KNOTS)
    assert curved.count() == 9 and limited == 1 and not curved.closed
    assert curved._knots[0] == mixed._knots[0] and curved._knots[1] == mixed._knots[1]
    assert curved._knots[8] == mixed._knots[6]
    for i in range(7):
        assert Bool(trimmed(mixed,i,CornerStyle.ROUND,20)) == (i == 2 or i == 3)

    var book = Studio()
    var before = p._knots.copy()
    book.append_curve(p^,0x55BBCC99,4.5,0,filled=True)
    var slots: List[Int] = [0]
    assert book.move_marks(slots,18,34)
    var single = CornerSpec(0,CornerStyle.ROUND,20)
    book.shape_corners(0,single)
    assert book.curve_knots_used == 5 and book.curves[0]._knots[0] == start
    assert book.offset(0).x == 18 and book.marks[0].filled and book.curve_info[0].width == 4.5
    assert book.marks[0].color == 0x55BBCC99
    book.undo()
    assert book.curves[0]._knots == before and book.curve_knots_used == 4
    book.redo()
    assert book.curves[0]._knots[1] == stop
    book.undo()
    var data = corner_wire.encode(0,spec)
    assert len(data) == 9
    for i in range(1,9):
        var bad = data.copy()
        bad[i] = 255
        reject(book,bad^)
    var short = data.copy()
    _ = short.pop()
    reject(book,short^)
    reject(book,corner_wire.encode(0,CornerSpec(0,CornerStyle.BEVEL,0)))
    book.contour_cost = CONTOUR_HISTORY
    reject(book,data.copy())
    book.contour_cost = 0
    var cold = Recovery()
    cold.has_header = True
    cold.apply(book,data^)
    assert not book.can_redo() and book.curves[0]._knots == rounded._knots
    assert book.layers[0].visibility.cached_bounds(0) == book.bounds(0)
    print("Passed round, bevel, mixed path, short edge, seam, undo, refusal and replay")
