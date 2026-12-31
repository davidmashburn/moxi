"""Pixel-edge tracing agrees with exhaustive small binary masks."""
from moxi.pixel_channel import LIMIT
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.pixel_outline import PixelOutline
from moxi_vector.studio import MAX_PATH_KNOTS, measure_curve


def mask(bits: Int, reverse: Bool) raises -> BezierPath:
    var outline = PixelOutline()
    for j in range(9):
        var i = 8-j if reverse else j
        if bits & (1<<i):
            outline.add(i%3,i//3,i%3+1,i//3+1)
    return outline^.finish()


def validate(bits: Int) raises:
    var path = mask(bits,False)
    var other = mask(bits,True)
    assert path.closed and path.even_odd and path.count() == other.count()
    _ = measure_curve(path,1,True)
    var area = 0
    var pixels = 0
    for i in range(path.count()):
        var a = path.knot(i)
        var b = path.knot(path.next_index(i))
        var c = path.knot(path.previous_index(i))
        assert a == other.knot(i) and a.outgoing == BezierKind.LINE
        assert (a.x == b.x) != (a.y == b.y)
        assert (a.x == b.x) != (a.x == c.x)
        area += Int(a.x*(b.y-a.y))
    for j in range(9):
        var inside = False
        for i in range(path.count()):
            var a = path.knot(i)
            var b = path.knot(path.next_index(i))
            if Int(a.x) > j%3 and (Int(a.y) > j//3) != (Int(b.y) > j//3):
                inside = not inside
        assert inside == Bool(bits & (1<<j))
        pixels += Int(inside)
    assert area == pixels


def main() raises:
    for bits in range(1,512):
        validate(bits)
    var diagonal = mask(0b100010001,False)
    assert diagonal.count() == 12
    for i in range(3):
        assert diagonal.knot(i*4+3).loop == 4
    var ring = mask(0b111101111,False)
    assert ring.count() == 8 and ring.compound()
    var large = PixelOutline()
    for i in range(16384):
        large.add(0,i*64,LIMIT,(i+1)*64)
    var square = large^.finish()
    assert square.count() == 4 and not square.compound()
    assert square.knot(2).x == Float64(LIMIT) and square.knot(2).y == Float64(LIMIT)
    for n in range(2):
        var busy = PixelOutline()
        for i in range(MAX_PATH_KNOTS//4+n):
            busy.add(i*2,0,i*2+1,1)
        if not n:
            var exact = busy^.finish()
            assert exact.count() == MAX_PATH_KNOTS
        else:
            var failed = False
            try:
                _ = busy^.finish()
            except:
                failed = True
            assert failed
    var noisy = PixelOutline()
    var capped = False
    try:
        for i in range(MAX_PATH_KNOTS+1):
            noisy.add(i*2,0,i*2+1,1)
    except:
        capped = True
    assert capped
    var empty = PixelOutline()
    var refused = False
    try:
        _ = empty^.finish()
    except:
        refused = True
    assert refused
    print("Passed 511 binary masks, winding, holes, corner ties, million-square seams and node limits")
