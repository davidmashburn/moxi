"""Cut round dashes in page space, preserving endpoints, seams and edit history."""
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath, bezier_bounds
from moxi_vector.shapes import ShapeKind, shape_path
from moxi_vector.stroke_style import StrokeStyle, CapStyle
from moxi_vector.parallel import JoinStyle
from moxi_vector.dashes import DashGuide, DashPattern, DASH_LIMIT
from moxi_vector.studio import Studio, CONTOUR_HISTORY
from recovery import Recovery
import simplify_wire


def loops(path: BezierPath) raises -> Int:
    path.validate_loops()
    var n = 0
    for p in path._knots:
        n += Int(p.loop != 0)
    return max(1,n)


def reject(guide: DashGuide, spec: DashPattern) raises:
    var refused = False
    try:
        _ = guide.expand(3,spec)
    except:
        refused = True
    assert refused


def main() raises:
    # An open guide circles back once within its first dash. Retain
    # both boundaries of that dash before appending the second dash.
    var turn = BezierPath()
    turn.append_line(0,0)
    turn.append_line(40,0)
    turn.append_line(40,40)
    turn.append_line(0,40)
    turn.append_line(0,0)
    turn.append_line(-60,0)
    var looped = DashGuide(turn)
    var chain = looped.expand(8,DashPattern(160,20,0,False))
    assert loops(chain) == 3
    var line = BezierPath()
    line.append_line(10,100)
    line.append_line(105,100)
    var guide = DashGuide(line)
    var shape = guide.expand(8,DashPattern(12,18,0,False))
    assert loops(shape) == 4 and shape.count() == 24
    var bounds = bezier_bounds(shape)
    assert abs(bounds.x0-6) < 0.001 and abs(bounds.x1-109) < 0.001
    var flat = StrokeStyle(CapStyle.BUTT,JoinStyle.MITER,4)
    var square = StrokeStyle(CapStyle.SQUARE,JoinStyle.BEVEL,4)
    var dashed = guide.expand(8,DashPattern(12,18,0,False),flat)
    assert loops(dashed) == 4 and dashed.count() == 16
    assert abs(bezier_bounds(dashed).x0-10) < 1e-7 and abs(bezier_bounds(dashed).x1-105) < 1e-7
    var alternating = DashPattern(12,18,0,False)
    alternating.count = 4
    alternating.lengths[2] = 4
    alternating.lengths[3] = 6
    var short_long = guide.expand(8,alternating,flat)
    assert loops(short_long) == 5 and short_long.count() == 20
    for i in range(5):
        var x = 10+40*(i//2)+30*(i%2)
        assert short_long._knots[4*i].x == Float64(x)
        assert short_long._knots[4*i+1].x == Float64(x+12-8*(i%2))
    alternating.phase = 0.85
    assert loops(guide.expand(8,alternating,flat)) == 5
    alternating.fit = True
    assert loops(guide.expand(8,alternating,flat)) == 5
    alternating.fit = False
    alternating.phase = 0
    alternating.lengths[2] = 0
    assert loops(guide.expand(8,alternating,flat)) == 3
    assert loops(guide.expand(8,alternating,square)) == 5
    alternating.lengths[2] = 6
    alternating.lengths[1] = 0
    var merged = guide.expand(8,alternating,flat)
    assert loops(merged) == 4 and merged._knots[1].x == 28
    alternating.count = 9
    reject(guide,alternating)
    # A dash ending exactly at the start has no visible flat cap.
    var clipped = guide.expand(8,DashPattern(7,43,0.14,False),flat)
    assert loops(clipped) == 2 and clipped._knots[0].x == 53
    var single = guide.expand(8,DashPattern(50,45,0,False),flat)
    assert not single.compound() and single.count() == 4
    var dotted = guide.expand(8,DashPattern(0,30,0,True),square)
    assert loops(dotted) == 4 and dotted.count() == 16
    assert abs(bezier_bounds(dotted).x0-6) < 1e-7 and abs(bezier_bounds(dotted).x1-109) < 1e-7
    var failed = False
    var budget = 12
    try:
        _ = guide.expand_budget(8,DashPattern(12,18,0,False),flat,budget)
    except:
        failed = True
    assert failed
    var shifted = guide.expand(8,DashPattern(12,18,0.5,False))
    bounds = bezier_bounds(shifted)
    assert loops(shifted) == 3 and abs(bounds.x0-21) < 0.001 and abs(bounds.x1-101) < 0.001
    var dots = guide.expand(8,DashPattern(0,30,0,True))
    bounds = bezier_bounds(dots)
    assert loops(dots) == 4 and dots.count() == 16 and abs(bounds.x1-109) < 0.001
    reject(guide,DashPattern(1,300,0.5,False))
    reject(guide,DashPattern(1,0,0,False))
    reject(guide,DashPattern(0,0.01,0,False))
    var arch = BezierPath()
    arch.append_line(100,400)
    arch.append_cubic(100,100,800,100,800,400)
    var curve = DashGuide(arch)
    var start = perf_counter_ns()
    var sweep = curve.expand(6,DashPattern(32,18,0,True))
    print("Rounded arch",sweep.count(),"knots,",loops(sweep),"dashes in ns",perf_counter_ns()-start)
    assert 16 <= loops(sweep) <= 22
    var box = BezierPath()
    box.append_line(100,100)
    box.append_line(200,100)
    box.append_line(200,180)
    box.append_line(100,180)
    box.set_closed(True)
    var corners = DashGuide(box)
    var miters = corners.expand(6,DashPattern(25,25,0,True),flat)
    assert loops(miters) == 8 and miters.count() == 40
    var squares = corners.expand(6,DashPattern(0,50,0,True),square)
    assert loops(squares) == 8 and squares.count() == 32
    var fitted = corners.expand(6,DashPattern(25,25,0,True))
    assert loops(fitted) == 8
    assert loops(corners.expand(6,DashPattern(0,50,0,True))) == 8
    assert loops(corners.expand(6,DashPattern(30,20,0,False))) == 7
    reject(corners,DashPattern(500,20,0,False))
    var oval = shape_path(ShapeKind.ELLIPSE,0,0,200,140)
    var smooth = DashGuide(oval)
    var perimeter = smooth.measure.length
    var dots_oval = smooth.expand(8,DashPattern(0,perimeter/4,0,True),square)
    assert loops(dots_oval) == 4 and dots_oval.count() == 16
    var extent = bezier_bounds(dots_oval)
    assert abs(extent.x0+4) < 1e-7 and abs(extent.y0+4) < 1e-7
    var angled = BezierPath()
    angled.append_line(0,0)
    angled.append_line(50,0)
    angled.append_line(80,40)
    failed = False
    try:
        _ = DashGuide(angled).expand(8,DashPattern(0,50,0,True),square)
    except:
        failed = True
    assert failed
    var book = Studio()
    book.append_curve(box^,0x10203088,6,0)
    book.append_curve(line^,0x994455FF,8,0)
    assert book.move_marks([0],22,11)
    var before = book.curves[0]._knots.copy()
    var record = simplify_wire.encode(0,fitted,simplify_wire.DASHES)
    var journal = Recovery()
    journal.has_header = True
    journal.apply(book,record.copy())
    assert book.marks[0].filled and book.curves[0]._knots == fitted._knots
    assert book.layers[0].slots[0] == 0 and book.offset(0).x == 22 and book.marks[0].color == 0x10203088
    assert not book.can_dash(0)
    book.undo()
    assert book.can_dash(0) and book.curves[0]._knots == before
    for i in range(3):
        var bad = record.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            book.contour_cost = CONTOUR_HISTORY
        else:
            book.layers[0].style.locked = True
        var failed = False
        try:
            journal.apply(book,bad^)
        except:
            failed = True
        book.contour_cost = 0
        book.layers[0].style.locked = False
        assert failed and book.can_redo()
    book.redo()
    assert book.curves[0]._knots == fitted._knots
    book.undo()
    book.expand_dashes(1,shape^)
    assert not book.can_redo() and book.curves[0]._knots == before
    var long = BezierPath()
    long.append_line(0,0)
    long.append_line(2555,0)
    var many = DashGuide(long)
    start = perf_counter_ns()
    var row = many.expand(3,DashPattern(4,6,0,False))
    print("Full dash row",row.count(),"knots in ns",perf_counter_ns()-start)
    assert loops(row) == DASH_LIMIT
    reject(many,DashPattern(4,5,0,False))
    print("Passed exact and fitted intervals, phase, seam, dot, history, refusal and recovery")
