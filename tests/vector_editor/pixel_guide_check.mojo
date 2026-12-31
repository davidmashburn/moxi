"""Bounds and exact contour breaks for frozen brush guides."""
from moxi_vector.bezier import BezierKind, BezierKnot, BezierPath
from moxi_vector.pixel_guide import PixelGuide, GuideCursor, MAX_GUIDE_KNOTS, MAX_GUIDE_LENGTH


def reject(path: BezierPath, dx: Float64 = 0):
    var failed = False
    try:
        _ = PixelGuide(path,dx)
    except:
        failed = True
    assert failed


def square(mut path: BezierPath, x: Float64) raises:
    var start = path.count()
    path.append_line(x,0)
    path.append_line(x+2,0)
    path.append_line(x+2,2)
    path.append_line(x,2)
    path.close_loop(start)


def main() raises:
    var line = BezierPath()
    reject(line)
    line.append_line(0,0)
    reject(line)
    line.append_line(Float64(MAX_GUIDE_LENGTH),0)
    var long = PixelGuide(line)
    assert long.count() == 2 and long.length == MAX_GUIDE_LENGTH
    var sparse = GuideCursor(long,1)
    assert sparse.next().start and sparse.next().x == 1
    reject(line,6*Float64(MAX_GUIDE_LENGTH))
    line.append_line(0,0)
    reject(line)

    var path = BezierPath()
    square(path,0)
    reject(path)
    square(path,8000)
    path.set_closed(True)
    var rings = PixelGuide(path,0.25,-2.5)
    assert rings.count() == 10 and rings.length == 16
    var cursor = GuideCursor(rings,1)
    for offset in [0,8000]:
        var start = cursor.next()
        assert start.start and start.x == 0.25+Float64(offset) and start.y == -2.5
        var p = start
        for _ in range(8):
            var q = cursor.next()
            assert not q.start and p.distance(q) == 1
            p = q
        assert p.distance(start) == 0
    assert cursor.done()

    var loop = BezierPath()
    loop.append_knot(BezierKnot(32,50,60,4,4,4,BezierKind.CUBIC))
    reject(loop)
    loop.set_closed(True)
    var petal = PixelGuide(loop)
    assert petal.count() > 4 and petal.length > 64

    var arc = BezierPath()
    arc.append_line(0,0)
    arc.append_cubic(0,32,32,32,32,0)
    var rev = arc.revision
    var guide = PixelGuide(arc)
    assert rev == arc.revision and guide.length > 63 and guide.length < 65
    arc.set_closed(True)
    assert PixelGuide(arc).length == guide.length+32
    var fine = GuideCursor(guide,3)
    var last = fine.next()
    assert last.start and last.x == 0 and last.y == 0
    var peak: Float64 = 0
    while not fine.done():
        var next = fine.next()
        assert not next.start and next.distance(last) <= 3.000001
        peak = max(peak,next.y)
        last = next
    assert peak == 24 and last.x == 32 and last.y == 0

    var many = BezierPath()
    for i in range(MAX_GUIDE_KNOTS+1):
        many.append_line(Float64(i),0)
    reject(many)
    var dense = BezierPath()
    dense.append_line(0,0)
    for i in range(512):
        var x = Float64(i*64)
        dense.append_cubic(x,256,x+64,256,x+64,0)
    reject(dense)
    print("Open, closed, compound, offset, length, subdivision and point limits passed")
