"""Stroke silhouettes, pressure, non-simple refusal and exact history."""
from std.time import perf_counter_ns
from std.math import sin
from moxi_vector.bezier import bezier_hit, BezierHitState, BezierPath, flatten_bezier, bezier_bounds
from moxi_vector.nib import Nib
import response_panel as rp
from moxi_vector.ink import InkVertex
from moxi_vector.fill import fill_contains
from moxi_vector.outline import stroke_outline, OUTLINE_POINTS, _check_separation
from moxi_vector.studio import Studio, Mark, CONTOUR_HISTORY
from recovery import Recovery
import simplify_wire


def refuse(points: List[InkVertex]) raises:
    var failed = False
    try:
        _ = stroke_outline(points,4096)
    except:
        failed = True
    assert failed


def nib_checks() raises:
    var response = rp.Response()
    response.action(rp.ANGLE,0.75)
    response.action(rp.ROUNDNESS,0.2)
    var nib = response.nib()
    assert response.angle == 45 and response.roundness == 20
    var a = InkVertex(20,30,20)
    var b = InkVertex(80,30,20)
    var dot = nib.outline([a],4096)
    var contact = flatten_bezier(dot,0.005)
    assert dot.closed and dot.count() == 4
    assert fill_contains(contact,26,36) and not fill_contains(contact,22,28)
    # Support of the rotated ellipse along either Cartesian axis is sqrt(52).
    var box = bezier_bounds(dot)
    assert abs(box.x1-27.2111) < 0.005 and abs(box.y0-22.7889) < 0.005
    var flat = Nib(0,20)
    var sweep = flat.outline([a,b],4096)
    var strip = flat.strip(a,b)
    assert strip.a.y == 32 and strip.c.y == 28
    var outline = flatten_bezier(sweep,0.005)
    assert fill_contains(outline,10.1,30) and not fill_contains(outline,11,31.5)
    assert fill_contains(outline,50,31.9) and not fill_contains(outline,50,32.1)
    var varied = flat.outline([a,InkVertex(50,30,40),b],4096)
    var pressure = flatten_bezier(varied,0.005)
    assert fill_contains(pressure,50,33.9) and not fill_contains(pressure,50,34.1)
    var tall = Nib(90,5).outline([InkVertex(300000,800000,30)],4096)
    var bounds = bezier_bounds(tall)
    assert abs(bounds.y1-800015) < 1e-5 and abs(bounds.x0-299999.25) < 1e-5
    response.action(rp.RESET,0)
    assert response.roundness == 100 and response.angle == -30
    var restored = response.nib().outline([a,b],4096)
    var circle = stroke_outline([a,b],4096)
    assert restored.count() == circle.count()
    for i in range(circle.count()):
        assert restored.knot(i) == circle.knot(i)
    print("Nib orientation, pressure, clipping, caps and reset passed")


def loop_checks() raises:
    var a = InkVertex(20,20,10)
    var b = InkVertex(80,20,10)
    var c = InkVertex(80,60,10)
    var d = InkVertex(20,60,10)
    var points: List[InkVertex] = [a,c,b,d,a]
    var crossed = stroke_outline(points,4096)
    crossed.validate_loops()
    var count = 0
    for k in crossed._knots:
        count += Int(k.loop != 0)
    assert count == 3
    for x in range(10,90,2):
        for y in range(10,70,2):
            # Independent point-to-strip distance for this bow tie. Stay
            # away from the edge of the circular endpoint approximations.
            var u = Float64(x)+0.37
            var v = Float64(y)+0.39
            var dist: Float64 = 1e8
            for j in range(4):
                var p = points[j]
                var dx = points[j+1].x-p.x
                var dy = points[j+1].y-p.y
                var t = min(1.0,max(0.0,((u-p.x)*dx+(v-p.y)*dy)/(dx*dx+dy*dy)))
                dist = min(dist,(u-p.x-t*dx)**2+(v-p.y-t*dy)**2)
            if abs(dist-25) > 0.1:
                var hit = bezier_hit(crossed,u,v,0,True)
                assert hit == (BezierHitState.HIT if dist < 25 else BezierHitState.MISS)
    var too_small = False
    try:
        _ = stroke_outline([a,c,b,d,a],crossed.count()-1)
    except:
        too_small = True
    assert too_small
    var flat = Nib(0,20).outline([a,b,c,d,a],4096)
    flat.validate_loops()
    assert flat.compound() and bezier_hit(flat,50,22,0,True) == BezierHitState.MISS
    assert bezier_hit(flat,84,40,0,True) == BezierHitState.HIT
    # Convert variable pressure to one object, preserving its contour
    # breaks through the ordinary expansion record and both exchanges.
    c.width = 22
    var book = Studio()
    book.append_mark(Mark([a,b,c,d,a],book.color,0))
    var converted = book.outline_stroke(0)
    assert converted.compound() and bezier_hit(converted,50,40,0,True) == BezierHitState.MISS
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,simplify_wire.encode(0,converted,simplify_wire.EXPAND))
    assert book.curves[0]._knots == converted._knots
    book.undo()
    assert book.marks[0].points[2].width == 22
    book.redo()
    assert book.curves[0]._knots == converted._knots


def seam_guard() raises:
    # Only the last segment of the rectangle and the first segment of
    # the second loop touch. Those are adjacent in storage, not on paper.
    var path = BezierPath()
    path.append_line(20,0)
    path.append_line(20,20)
    path.append_line(0,20)
    path.append_line(0,0)
    path.close_loop(0)
    path.append_line(4,-3)
    path.append_cubic(8,1,12,1,16,-3)
    path.append_line(16,-10)
    path.append_line(4,-10)
    path.close_loop(4)
    path.set_closed(True)
    path.validate_loops()
    var rejected = False
    try:
        _check_separation(path)
    except:
        rejected = True
    assert rejected


def main() raises:
    nib_checks()
    loop_checks()
    seam_guard()
    var a = InkVertex(20,20,10)
    var b = InkVertex(80,20,10)
    var c = InkVertex(80,60,10)
    var d = InkVertex(20,60,10)
    var fill = Studio()
    fill.append_mark(Mark([a,b,b,c,d,a,a],0x785432A1,0,True))
    fill.append_mark(Mark([b,c,d],0x897632FF))
    assert fill.move_marks([0],25,2)
    var box = fill.bounds(0)
    var record = simplify_wire.to_path(0)
    var reader = Recovery()
    reader.has_header = True
    assert len(record) == 5 and not fill.can_promote(1)
    fill.current_layer = 1
    reader.apply(fill,record.copy())
    fill.current_layer = 0
    assert not fill.can_promote(0) and fill.curves[0].closed and fill.curves[0].count() == 4
    var after = fill.bounds(0)
    # Bezier bounds include an outward guard even for straight segments.
    assert 0.0 <= box.x0-after.x0 < 1e-10 and 0.0 <= box.y0-after.y0 < 1e-10
    assert 0.0 <= after.x1-box.x1 < 1e-10 and 0.0 <= after.y1-box.y1 < 1e-10
    assert fill.marks[0].color == 0x785432A1
    assert fill.marks[0].filled and fill.marks[1].curve == -1 and not len(fill.marks[0].points)
    fill.undo()
    assert fill.can_promote(0) and len(fill.marks[0].points) == 7 and fill.curve_knots_used == 0
    assert fill.marks[0].filled and fill.marks[0].points[5].width == 10
    fill.layers[0].style.locked = True
    assert not fill.can_promote(0)
    fill.layers[0].style.locked = False
    record.append(0)
    var rejected = False
    try:
        reader.apply(fill,record^)
    except:
        rejected = True
    assert rejected and fill.can_redo()
    fill.redo()
    assert fill.curve_knots_used == 4 and fill.bounds(0) == after
    fill.undo()
    fill.promote_fill(0)
    assert not fill.can_redo() and len(fill.curves) == 1
    var dot = stroke_outline([a,a,InkVertex(20,20,2)],4096)
    assert dot.closed and dot.count() == 4
    var line = stroke_outline([a,InkVertex(30,20,10),b],4096)
    assert line.closed and line.count() == 6
    var retraced = stroke_outline([a,b,a],4096)
    assert retraced.count() == 6
    var elbow = stroke_outline([a,b,c],4096)
    var samples = flatten_bezier(elbow,0.01)
    assert fill_contains(samples,76,24) and fill_contains(samples,83,17)
    assert not fill_contains(samples,74,26) and not fill_contains(samples,84,16)
    var pressure: List[InkVertex] = [a,InkVertex(50,20,32),b]
    var wide = stroke_outline(pressure,4096)
    var outline = flatten_bezier(wide,0.01)
    assert fill_contains(outline,50,35.9) and not fill_contains(outline,50,36.1)
    assert fill_contains(outline,15.1,20) and not fill_contains(outline,14.9,20)
    var band = stroke_outline([a,b,c,d,a],4096)
    assert band.compound()
    band.validate_loops()
    assert bezier_hit(band,50,40,0,True) == BezierHitState.MISS
    assert bezier_hit(band,50,20,0,True) == BezierHitState.HIT
    # The end caps are tangent at (-3,-4), inside both quarter arcs.
    # Their cubic approximations cross twice, away from the fragment joins.
    var pinch: List[InkVertex] = [InkVertex(0,0,10),InkVertex(100,0,10),
        InkVertex(100,100,10),InkVertex(-100,100,10),InkVertex(-100,-100,10),
        InkVertex(-6,-8,10)]
    refuse(pinch)
    pinch[5].y = -8.1
    _ = stroke_outline(pinch,4096)
    refuse([a,InkVertex(20,20,0)])
    var many = List[InkVertex]()
    for i in range(OUTLINE_POINTS):
        var t = Float64(i)
        many.append(InkVertex(t*2,100+sin(t/20)*8,10+sin(t/15)*5))
    var start = perf_counter_ns()
    var ripple = stroke_outline(many,4096)
    print("Pressure outline",len(many),"samples",ripple.count(),"nodes ns",perf_counter_ns()-start)
    assert ripple.closed and ripple.count() > 32
    many.append(b)
    refuse(many)
    var book = Studio()
    book.append_mark(Mark(pressure.copy(),0xF01234AA,0))
    var p = BezierPath()
    p.append_line(5,8)
    p.append_cubic(38,83,91,30,112,80)
    book.append_curve(p^,0x123456FF,4,0)
    assert book.move_marks([0,1],8,-3)
    var before = book.curve_samples_used
    var result = book.outline_stroke(0)
    var data = simplify_wire.encode(0,result,simplify_wire.EXPAND)
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,data.copy())
    assert book.marks[0].filled and book.marks[0].curve == 1 and not len(book.marks[0].points)
    assert book.marks[0].color == 0xF01234AA and book.offset(0).x == 8
    assert book.curves[1]._knots == result._knots
    assert book.layers[0].visibility.cached_bounds(0) == book.bounds(0)
    assert book.curve_knots_used == result.count()+2
    var curve = book.outline_stroke(1)
    book.expand_stroke(1,curve^)
    assert book.marks[1].filled and book.curves[0].closed and book.curve_info[0].width == 4
    book.undo()
    assert not book.marks[1].filled and not book.curves[0].closed
    assert book.curves[0]._knots[1].in_x == 91
    book.undo()
    assert not book.marks[0].filled and book.marks[0].curve == -1
    assert book.marks[0].points[1].width == 32 and book.curve_samples_used == before
    assert book.layers[0].visibility.cached_bounds(0) == book.bounds(0)
    var rev = book.revision
    for i in range(5):
        var bad = data.copy()
        if i == 0:
            bad[4] = 255
        elif i == 1:
            bad[len(bad)-1] ^= 1
        elif i == 2:
            _ = bad.pop()
        elif i == 3:
            book.layers[0].style.locked = True
        else:
            book.contour_cost = CONTOUR_HISTORY
        var failed = False
        try:
            replay.apply(book,bad^)
        except:
            failed = True
        book.layers[0].style.locked = False
        book.contour_cost = 0
        assert failed and book.revision == rev and book.can_redo()
    book.redo()
    book.redo()
    assert book.marks[0].filled and book.marks[1].filled
    book.append_curve(line^,0x123456FF,1,0)
    book.undo()
    book.undo()
    book.undo()
    assert len(book.curves) == 3 and book.curve_knots_used == 2
    book.append_curve(elbow^,0x123456FF,1,0)
    assert not book.can_redo() and len(book.curves) == 2 and book.marks[2].curve == 1
    assert book.curves[0].count() == 2 and book.curve_samples_used > before
    print("Passed dots, retracing, elbow, variable widths, curves, history, replay and branching")
