"""End caps, corner limits, winding, journal and budget contracts."""
from moxi_vector.bezier import BezierPath, BezierKind, bezier_bounds
from moxi_vector.contours import reverse_direction
from moxi_vector.parallel import JoinStyle
from moxi_vector.stroke_style import CapStyle, StrokeSide, StrokeStyle, styled_outline, expand_uniform
from moxi_vector.shapes import ShapeKind, shape_path
from moxi_vector.studio import Studio
from recovery import Recovery
import simplify_wire


def refused(path: BezierPath, width: Float64, limit: Float64 = 4) raises:
    var failed = False
    try:
        _ = styled_outline(path,width,StrokeStyle(CapStyle.BUTT,JoinStyle.MITER,limit))
    except:
        failed = True
    assert failed


def elbow() raises:
    for direction in range(2):
        var p = BezierPath()
        p.append_line(0,0)
        p.append_line(100,0)
        p.append_line(100,100.0 if direction else -100.0)
        for cap in range(3):
            for join in range(3):
                var style = StrokeStyle(CapStyle(cap),JoinStyle(join),4)
                var q = styled_outline(p,20,style)
                var bounds = bezier_bounds(q)
                assert abs(bounds.x0-(-10.0 if cap else 0.0)) < 1e-8 and abs(bounds.x1-110) < 1e-8
                assert abs((bounds.y1 if direction else -bounds.y0)-(110.0 if cap else 100.0)) < 1e-8
                var curves = 0
                var tip = False
                for k in q._knots:
                    curves += Int(k.outgoing == BezierKind.CUBIC)
                    tip |= k.x == 110 and k.y == (-10.0 if direction else 10.0)
                assert tip == (join == 0)
                assert curves == (4 if cap == 1 else 0)+Int(join == 1)
            var short = styled_outline(p,20,StrokeStyle(CapStyle(cap),JoinStyle.MITER,1.2))
            var bevel = styled_outline(p,20,StrokeStyle(CapStyle(cap),JoinStyle.BEVEL,4))
            assert short._knots == bevel._knots
        refused(p,1,0.5)
        refused(p,0)
        refused(p,257)
        var budget = 0
        var failed = False
        try:
            _ = expand_uniform(p,6,StrokeStyle.round(),4096,budget)
        except:
            failed = True
        assert failed


def closed() raises:
    for i in range(2):
        var p = shape_path(ShapeKind.RECTANGLE if not i else ShapeKind.ELLIPSE,0,0,200,140)
        for direction in range(2):
            for j in range(3):
                var q = styled_outline(p,16,StrokeStyle(CapStyle.BUTT,JoinStyle(j),4))
                assert q.closed and q.compound() and not q.even_odd
                var loops = 0
                var start = 0
                var area: Float64 = 0
                for k in range(q.count()):
                    var s = q._segment(k)
                    area += s.p0.x*s.p3.y-s.p3.x*s.p0.y
                    if q._knots[k].loop:
                        assert Int(q._knots[k].loop) == k+1-start
                        assert (area > 0) == ((loops == 0) != Bool(direction))
                        start = k+1
                        area = 0
                        loops += 1
                assert loops == 2 and start == q.count()
            for side in range(-1,2,2):
                var aligned = styled_outline(p,8.5,StrokeStyle.round(),side=StrokeSide(side))
                assert aligned.compound()
                var bounds = bezier_bounds(aligned)
                var margin = 8.5 if side == 1 else 0.0
                assert abs(bounds.x0+margin) < 1e-6 and abs(bounds.y1-140-margin) < 1e-6
                for j in range(p.count()):
                    var knot = aligned._knots[j]
                    knot.loop = 0
                    assert knot == p._knots[j]
                var rail = aligned.contour(p.count())
                assert abs(bezier_bounds(rail).x0+Float64(side)*8.5) < 1e-6
            var failed = False
            try:
                _ = styled_outline(p,80,StrokeStyle.round(),side=StrokeSide.INSIDE)
            except:
                failed = True
            assert failed
            reverse_direction(p)
        refused(p,150)
        var book = Studio()
        book.append_curve(p^,0xCD2233FF,12,0)
        var path = book.outline_stroke(0)
        var frame = simplify_wire.encode(0,path,simplify_wire.EXPAND)
        var replay = Recovery()
        replay.has_header = True
        replay.apply(book,frame^)
        assert book.marks[0].filled and book.curves[0]._knots == path._knots
        book.undo()
        assert not book.marks[0].filled and not book.curves[0].compound()
        book.redo()
        assert book.curves[0].compound()


def main() raises:
    elbow()
    closed()
    var p = BezierPath()
    p.append_line(0,0)
    p.append_line(100,0)
    var square = StrokeStyle(CapStyle.SQUARE,JoinStyle.MITER,4)
    var line = styled_outline(p,0.5,square)
    assert abs(bezier_bounds(line).x0+0.25) < 1e-8 and abs(bezier_bounds(line).x1-100.25) < 1e-8
    p.append_line(0,0)
    refused(p,10)
    var c = BezierPath()
    c.append_line(0,0)
    c.append_cubic(100,0,100,100,200,100)
    var path = styled_outline(c,10,square)
    var curves = 0
    for k in path._knots:
        curves += Int(k.outgoing == BezierKind.CUBIC)
    assert curves >= 2 and path.closed
    print("Uniform strokes, all caps and joins, miter fallback, holes, budgets, undo and replay passed")
