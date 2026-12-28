"""Normal distance, winding, joins, refusals and edit history for Offset."""
from moxi_vector.lettering import lettering, Baseline
from moxi_vector.bezier import bezier_bounds
from moxi_vector.gradient import Gradient
from moxi_vector.studio import Studio
from recovery import Recovery
import offset_wire
from std.math import sqrt
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath, BezierKind, flatten_bezier, _distance
from moxi_vector.contours import reverse_direction
from moxi_vector.ink import InkVertex
from moxi_vector.parallel import JoinStyle, offset_contour
from moxi_vector.shapes import ShapeKind, shape_path


def refused(path: BezierPath, distance: Int, join: JoinStyle = JoinStyle.MITER) raises:
    var failed = False
    try:
        _ = offset_contour(path,distance,join)
    except:
        failed = True
    assert failed


def check_samples(source: BezierPath, path: BezierPath, distance: Int, sign: Int) raises -> Float64:
    # Finite differences and a much finer polyline, independent of the fit.
    var points = flatten_bezier(path,0.001)
    var worst: Float64 = 0
    for i in range(source.count()):
        var s = source._segment(i)
        for j in range(101):
            var t = Float64(j)/100
            var a = s.at(max(0.0,t-1e-6))
            var b = s.at(min(1.0,t+1e-6))
            var p = s.at(t)
            var x = b.x-a.x
            var y = b.y-a.y
            var d = Float64(sign*distance)/sqrt(x*x+y*y)
            var target = InkVertex(p.x+d*y,p.y-d*x,0)
            var nearest: Float64 = 1e8
            for k in range(1,len(points)):
                nearest = min(nearest,_distance(target,points[k-1],points[k]))
            worst = max(worst,nearest)
    assert worst < 0.013
    return worst


def check_smooth(var path: BezierPath, amount: Int) raises:
    path.even_odd = True
    for i in range(2):
        for j in range(2):
            var d = amount if j else -amount
            var t = perf_counter_ns()
            var q = offset_contour(path,d,JoinStyle.MITER)
            var elapsed = perf_counter_ns()-t
            assert q.closed and q.even_odd
            var worst = check_samples(path,q,d,1 if not i else -1)
            if not i:
                print(path.count(),"source knots, offset",d,"knots",q.count(),"max sample error",worst,"ns",elapsed)
        reverse_direction(path)


def joins() raises:
    var box = shape_path(ShapeKind.RECTANGLE,0,0,160,100)
    for _ in range(2):
        for i in range(3):
            var style = JoinStyle(i)
            var q = offset_contour(box,8,style)
            assert q.count() == (4 if not i else 8)
            var curves = 0
            for k in q._knots:
                curves += Int(k.outgoing == BezierKind.CUBIC)
                assert -8.0 <= k.x <= 168 and -8.0 <= k.y <= 108
            assert curves == (4 if i == 1 else 0)
            var inner = offset_contour(box,-8,style)
            assert inner.count() == 4
            for k in inner._knots:
                assert (k.x == 8 or k.x == 152) and (k.y == 8 or k.y == 92)
            refused(box,-51,style)
        reverse_direction(box)
    var wide = offset_contour(box,128,JoinStyle.ROUND)
    var turns = 0
    for i in range(wide.count()):
        var arc = wide._segment(i)
        if arc.kind == BezierKind.CUBIC:
            turns += 1
            for j in range(101):
                var p = arc.at(Float64(j)/100)
                var x = max(0.0,max(-p.x,p.x-160))
                var y = max(0.0,max(-p.y,p.y-100))
                assert abs(sqrt(x*x+y*y)-128) < 0.01
    assert turns == 8
    var star = shape_path(ShapeKind.STAR,10,10,310,310)
    for d in range(-1,2,2):
        var outline = offset_contour(star,d*7,JoinStyle.ROUND)
        assert outline.count() > star.count()
        var bevel = offset_contour(star,d*7,JoinStyle.BEVEL)
        assert bevel.count() == 15


def history() raises:
    var book = Studio()
    var path = shape_path(ShapeKind.ELLIPSE,20,20,120,120)
    path.even_odd = True
    var ramp = Gradient(0x778899FF,25,70,90,70)
    book.append_curve(path^,0x223344FF,3,0,True,True,0x987654FF,ramp)
    assert book.move_marks([0],18,22)
    var q = offset_contour(book.curves[0],-7,JoinStyle.ROUND)
    var copy = offset_wire.resolved(0,q,True)
    var apply = offset_wire.resolved(0,q,False)
    var recovery = Recovery()
    recovery.has_header = True
    recovery.apply(book,copy^)
    assert len(book.marks) == 2 and book.curves[1].even_odd
    var paint = book.path_paint(0)
    paint.ramp = ramp.shifted(18,22)
    assert book.path_paint(1) == paint
    assert book.curves[1]._knots[0].x == q._knots[0].x+18
    assert book.curves[1]._knots[0].y == q._knots[0].y+22
    book.undo()
    var rev = book.revision
    for i in range(6):
        var bad = apply.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad.append(0)
        elif i == 2:
            bad[5] = 2
        elif i == 3:
            bad[1] = 2
        elif i == 4:
            bad[len(bad)-1] ^= 1
        else:
            q.even_odd = False
            bad = offset_wire.resolved(0,q,False)
        var failed = False
        try:
            recovery.apply(book,bad^)
        except:
            failed = True
        assert failed and book.can_redo() and book.revision == rev
    book.redo()
    assert len(book.marks) == 2
    book.undo()
    recovery.apply(book,apply^)
    assert book.curves[0].even_odd and not book.can_redo()
    assert book.offset(0).x == 18 and book.path_paint(0).ramp == ramp
    assert book.curves[0]._knots[0].x == q._knots[0].x
    assert book.layers[0].visibility.cached_bounds(0) == book.bounds(0)


def add(mut path: BezierPath, loop: BezierPath) raises:
    var start = path.count()
    for k in loop._knots:
        path.append_knot(k)
    path.close_loop(start)


def compounds() raises:
    var inner = shape_path(ShapeKind.ELLIPSE,50,50,150,150)
    var outer = shape_path(ShapeKind.ELLIPSE,0,0,200,200)
    for turn in range(2):
        var path = BezierPath()
        add(path,inner)
        add(path,outer)
        add(path,shape_path(ShapeKind.RECTANGLE,90,90,110,110))
        path.set_closed(True)
        if not turn:
            refused(path,6)
            path.even_odd = True
        var q = offset_contour(path,6,JoinStyle.ROUND)
        q.validate_loops()
        var hole = q.contour(0)
        var rim = q.contour(hole.count())
        var island = q.contour(hole.count()+rim.count())
        assert abs(bezier_bounds(hole).x0-56) < 1e-5
        assert abs(bezier_bounds(rim).x0+6) < 1e-5
        assert abs(bezier_bounds(island).x0-84) < 1e-5
        assert q.even_odd == path.even_odd
        refused(path,24)
        reverse_direction(inner)
    var separate = BezierPath()
    add(separate,shape_path(ShapeKind.RECTANGLE,0,0,100,100))
    add(separate,shape_path(ShapeKind.RECTANGLE,120,0,220,100))
    separate.set_closed(True)
    assert offset_contour(separate,9,JoinStyle.ROUND).count() == 16
    refused(separate,10,JoinStyle.ROUND)
    refused(separate,11,JoinStyle.BEVEL)
    var letter = lettering("O").placed(300,400,320,Baseline.CENTER)
    var wider = offset_contour(letter,3,JoinStyle.ROUND)
    assert wider.compound() and bezier_bounds(wider).x0 < bezier_bounds(letter).x0
    print("Letter O from",letter.count(),"to",wider.count(),"knots")


def main() raises:
    check_smooth(shape_path(ShapeKind.ELLIPSE,-100,-100,100,100,ellipse_segments=4),25)
    check_smooth(shape_path(ShapeKind.ELLIPSE,-130,-60,130,60),13)
    check_smooth(shape_path(ShapeKind.ROUNDED_RECTANGLE,0,0,156,92,corner_radius=24),9)
    var wave = BezierPath()
    wave.append_line(0,0)
    wave.append_line(50,0)
    wave.append_cubic(95,0,95,40,140,40)
    wave.append_line(190,40)
    wave.append_line(190,150)
    wave.append_line(0,150)
    wave.set_closed(True)
    var q = offset_contour(wave,6,JoinStyle.ROUND)
    assert q.count() > wave.count()
    var disk = shape_path(ShapeKind.ELLIPSE,-10,-10,10,10)
    refused(disk,-11)
    refused(disk,0)
    refused(disk,129)
    refused(disk,2,JoinStyle(3))
    compounds()
    history()
    joins()
    print("Passed curved offsets, round and bevel joins, collapse refusal and winding")
