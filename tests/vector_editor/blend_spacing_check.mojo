"""Spacing, paint acceleration, rounding and step budgets for expanded blends."""
from moxi_vector import blend as b
from moxi_vector.bezier import BezierPath
from moxi_vector.studio import Studio


def sweep() raises:
    for mode in range(b.EVEN,b.CENTER+1):
        for power in [0,1,37,99,100]:
            for bias in [-100,-1,0,1,100]:
                var profile = b.BlendSpacing(mode,power,bias)
                for n in range(2,b.MAX_STEPS+2):
                    var last = -1.0
                    var previous = -1.0
                    for i in range(n+1):
                        var t,p,q = profile.weights(i,n)
                        var tint = Float64(p)/Float64(q)
                        assert last < t <= 1 and previous < tint <= 1
                        assert abs(tint-(t+Float64(bias)*0.01*t*(1-t))) < 1e-12
                        if i == 0 or i == n or mode == b.EVEN or power == 0:
                            assert t == Float64(i)/Float64(n)
                        if i == 0 or i == n:
                            assert t == tint
                        if i > 0 and 2*i < n and power:
                            if mode == b.START or mode == b.ENDS:
                                assert t < Float64(i)/Float64(n)
                            elif mode == b.END or mode == b.CENTER:
                                assert t > Float64(i)/Float64(n)
                        last = t
                        previous = tint


def square(mut book: Studio, x: Float64, color: UInt32, edge: UInt32, width: Float64) raises:
    var path = BezierPath()
    path.append_line(x,100)
    path.append_line(x+40,100)
    path.append_line(x+40,140)
    path.append_line(x,140)
    path.set_closed(True)
    book.append_curve(path^,color,width,0,filled=True,outline=edge)


def main() raises:
    sweep()
    assert not b.BlendSpacing(b.CENTER+1).valid()
    assert not b.BlendSpacing(b.START,-1).valid()
    assert not b.BlendSpacing(b.END,101).valid()
    assert not b.BlendSpacing(b.EVEN,0,-101).valid()
    assert not b.BlendSpacing(b.ENDS,50,101).valid()
    var book = Studio()
    square(book,100,0x0000003F,0xFFFFFFFF,2)
    square(book,900,0xFFFFFFFF,0x0000003F,10)
    var even = b.blend(book,0,1,1)
    assert even.curves[0]._knots[0].x == 500
    assert even.path_paint(0).color == 0x8080809F
    var first = b.blend(book,0,1,1,spacing=b.BlendSpacing(b.START))
    assert first.curves[0]._knots[0].x == 300
    assert first.path_paint(0).width == 4 and first.path_paint(0).color == 0x4040406F
    var warm = b.blend(book,0,1,1,spacing=b.BlendSpacing(b.START,100,100))
    assert warm.curves[0]._knots == first.curves[0]._knots
    assert warm.path_paint(0).width == 4
    assert warm.path_paint(0).color == 0x70707093
    assert warm.path_paint(0).outline == 0x8F8F8FAB
    var dense = b.blend(book,0,1,b.MAX_STEPS,spacing=b.BlendSpacing(b.END,99,-100))
    assert len(dense.marks) == b.MAX_STEPS
    assert (dense.path_paint(b.MAX_STEPS-1).color >> 24) == 254
    var refused = False
    try:
        _ = b.blend(book,0,1,1,spacing=b.BlendSpacing(-1))
    except:
        refused = True
    assert refused and book.visible_count() == 2
    print("Blend distributions, strength, independent color bias, borders, opacity and width passed")
