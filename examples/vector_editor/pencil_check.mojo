"""Constant-width Pencil capture and bounded fit-on-lift acceptance."""
from std.math import sin
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierKind
from moxi_vector.ink import InkSample, InkVertex
from moxi_vector.pencil import PencilMode, PencilClosure, pencil_path
from moxi_vector.studio import Studio, MAX_PATH_KNOTS


def loops() raises:
    var setting = PencilClosure(PencilMode.LOOP,12)
    var p: List[InkVertex] = [InkVertex(0,0,3), InkVertex(40,0,3), InkVertex(40,80,3),
                              InkVertex(0,80,3), InkVertex(0,6,3)]
    var before = p.copy()
    assert setting.near(p,2) and not setting.near(p,2.001)
    assert not pencil_path(p,2,0).closed
    assert not pencil_path(p,3,0,closure=setting).closed
    var loop = pencil_path(p,2,0,closure=setting)
    assert loop.closed and loop.count() == 5 and loop._knots[4].y == 6
    assert len(p) == len(before)
    for i in range(len(p)):
        assert p[i].x == before[i].x and p[i].y == before[i].y
    p[4] = p[0]
    p.append(p[0])
    var exact = pencil_path(p,2,1,1,setting)
    assert exact.count() == 4 and exact.closed and not exact.compound()
    assert not setting.near(p,0.1)
    var retrace: List[InkVertex] = [p[0],p[1],p[0]]
    assert not setting.near(retrace,1)
    retrace[1] = InkVertex(13,0,3)
    retrace[2] = InkVertex(1,0.1,3)
    assert not setting.near(retrace,1)
    assert setting.near(retrace,10)
    retrace[2] = InkVertex(1,1,3)
    assert setting.near(retrace,1)
    var ring = List[InkVertex]()
    for i in range(80):
        var t = Float64(i)*3.141592653589793/40
        ring.append(InkVertex(50*sin(t),50*sin(t+1.5707963267948966),3))
    ring.append(ring[0])
    setting.mode = PencilMode.SOLID
    var open_path = pencil_path(ring,1,0.5)
    var shape = pencil_path(ring,1,0.5,closure=setting)
    var last = open_path._knots[open_path.count()-1]
    assert shape.closed and shape.count() == open_path.count()-1
    assert shape._knots[shape.count()-1].outgoing == BezierKind.CUBIC
    assert shape._knots[0].in_x == last.in_x and shape._knots[0].in_y == last.in_y
    var tiny: List[InkVertex] = [p[0],InkVertex(2,2,3),InkVertex(2,0,3),p[0]]
    assert not setting.near(tiny,1)
    var book = Studio()
    book.append_curve(shape^,0x12345680,3,0,filled=True)
    assert book.marks[0].filled and book.curves[0].closed
    book.undo()
    assert book.visible_count() == 0
    book.redo()
    assert book.visible_count() == 1
    print("Pencil loop target, zoom, retrace, repeated endpoint and fitted seam passed")


def main() raises:
    loops()
    var book = Studio()
    book.diameter = 4
    book.smooth = 0.5
    assert book.start(InkSample(0,0,10,0.1),uniform=True)
    for i in range(1,100):
        var x = Float64(i)
        assert book.live.append(InkSample(i,x,10+30*sin(x/30),x/100))
    assert book.live.append(InkSample(99,99,8,0))
    assert book.live.append_prediction(InkSample(100,100,100,0.8))
    assert book.live.predicted_points[0].width == 4
    for p in book.live.points:
        assert p.width == 4
    var raw = book.live.points.copy()
    var fit = pencil_path(book.live.points,1,book.smooth)
    assert 2 <= fit.count() < 100 and not fit.closed
    assert fit._knots[0].x == 0 and fit._knots[0].y == 10
    assert fit._knots[fit.count()-1].x == 99 and fit._knots[fit.count()-1].y == 8
    var curved = False
    for k in fit._knots:
        curved = curved or k.outgoing == BezierKind.CUBIC
    assert curved
    assert fit.max_knots == MAX_PATH_KNOTS
    var count = fit.count()
    var exact = pencil_path(book.live.points,1,0)
    var fallback = pencil_path(book.live.points,1,1,1)
    assert exact.count() == 100 and exact._knots == fallback._knots
    for i in range(100):
        assert raw[i].x == exact._knots[i].x and raw[i].y == exact._knots[i].y
    book.append_curve(fit^,book.color,book.diameter,book.current_layer)
    book.cancel()
    assert not book.active and book.curve_info[0].width == 4 and book.visible_count() == 1
    book.undo()
    assert book.visible_count() == 0
    book.redo()
    assert book.visible_count() == 1 and book.curves[0].count() == count
    assert book.start(InkSample(0,0,0,0.1))
    assert book.live.points[0].width < 4
    book.cancel()
    var dot: List[InkVertex] = [InkVertex(8,7,4)]
    assert not pencil_path(dot,1,1).count()
    dot.append(dot[0])
    dot.append(dot[0])
    assert not pencil_path(dot,1,1).count()
    dot.append(InkVertex(13,7,4))
    dot.append(InkVertex(13,45,4))
    assert pencil_path(dot,1,0).count() == 3
    assert pencil_path(dot,4,1).count() >= 3
    var sharp = pencil_path(dot,4,1)
    _ = sharp.split(0,0.5)
    assert sharp.count() == 4
    var many = List[InkVertex]()
    for i in range(MAX_PATH_KNOTS):
        many.append(InkVertex(Float64(i),Float64(i%3)*3,4))
    var start = perf_counter_ns()
    var path = pencil_path(many,4,0.5)
    var time = perf_counter_ns()-start
    assert 2 <= path.count() <= MAX_PATH_KNOTS
    many.append(InkVertex(0,0,4))
    assert not pencil_path(many,4,1).count()
    print("Pencil 100 samples to",count,"knots, 4096-sample fit ns",time)
