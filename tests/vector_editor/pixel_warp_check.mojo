"""Perspective taps, sparse support, reversed winding and extreme offsets."""
from moxi.pixel_tiles import MAX_SIDE, TileBounds
from moxi.pixel_warp import PHASE, CORNER_LIMIT, WarpCorners, WarpPoint, PixelWarp


def shape(offset: Int) -> WarpCorners:
    return WarpCorners(WarpPoint(offset,offset),WarpPoint(offset+168,offset+28),
                       WarpPoint(offset+144,offset+92),WarpPoint(offset+28,offset+84))


def independent(offset: Int) raises:
    # x = (210u+42v)/w, y = (35u+126v)/w, w = 1 + u/4 + v/2.
    # Cross-multiply and solve the two linear equations independently.
    var f = shape(offset)
    var warp = PixelWarp(160,96,f)
    assert warp.dx == offset and warp.dy == offset
    assert warp.width == 168 and warp.height == 92
    var reversed = PixelWarp(96,160,WarpCorners(f.a,f.d,f.c,f.b))
    var checked = 0
    for j in range(warp.height):
        for i in range(warp.width):
            var x = Float64(i)+0.5
            var y = Float64(j)+0.5
            var a = 210-0.25*x
            var b = 42-0.5*x
            var c = 35-0.25*y
            var d = 126-0.5*y
            var u = 160*(x*d-y*b)/(a*d-b*c)
            var v = 96*(y*a-x*c)/(a*d-b*c)
            var px,py = warp.taps(i,j)
            var ry,rx = reversed.taps(i,j)
            assert rx == px and ry == py
            if 0.0 <= u < 160 and 0.0 <= v < 96:
                checked += 1
                assert abs(Float64(px)-u*PHASE) <= 0.500001
                assert abs(Float64(py)-v*PHASE) <= 0.500001
    assert checked > 9_000
    for j in range(0,97,8):
        for i in range(0,161,8):
            var u = Float64(i)/160
            var v = Float64(j)/96
            var p = warp.forward(Float64(i),Float64(j))
            var w = 1+0.25*u+0.5*v
            assert abs(p.x-(210*u+42*v)/w) < 1e-9
            assert abs(p.y-(35*u+126*v)/w) < 1e-9


def supports() raises:
    var warp = PixelWarp(160,96,shape(-40))
    for top in range(0,96,64):
        for left in range(0,160,64):
            var box = TileBounds(left,top,min(left+64,160),min(top+64,96))
            var area = warp.project(box)
            for y in range(warp.height):
                for x in range(warp.width):
                    var u,v = warp.taps(x,y)
                    if ((2*box.x-1)*PHASE <= 2*u <= (2*box.right+1)*PHASE
                            and (2*box.y-1)*PHASE <= 2*v <= (2*box.bottom+1)*PHASE):
                        assert area.x <= x < area.right and area.y <= y < area.bottom


def main() raises:
    independent(0)
    independent(-MAX_SIDE)
    independent(MAX_SIDE)
    supports()
    # A forward pole between half and one pixel above the source,
    # then one inside the fringe. Both surfaces have finite targets.
    for span in [10,4]:
        var steep = PixelWarp(64,64,WarpCorners(WarpPoint(0,0),WarpPoint(1000,0),
                                               WarpPoint(span,32),WarpPoint(0,32)))
        var box = steep.project(TileBounds(0,0,64,64))
        assert box.x == 0 and box.y == 0 and box.right == 1000 and box.bottom == 32
    var wide = PixelWarp(2,2,WarpCorners.rectangle(100001,2))
    var below,_ = wide.taps(49999,0,True)
    var tie,_ = wide.taps(50000,0,True)
    assert below == 0 and tie == PHASE
    var frame = WarpCorners.rectangle(MAX_SIDE,MAX_SIDE)
    var warp = PixelWarp(MAX_SIDE,MAX_SIDE,frame)
    for i in [0,1,63,64,MAX_SIDE//2,MAX_SIDE-1]:
        var x,y = warp.taps(i,MAX_SIDE-1-i)
        assert x == i*PHASE+PHASE//2 and y == (MAX_SIDE-i)*PHASE-PHASE//2
    for p in [WarpPoint(0,0),WarpPoint(1,1),WarpPoint(-1,0),WarpPoint(CORNER_LIMIT+1,MAX_SIDE)]:
        var refused = False
        try:
            _ = PixelWarp(64,64,WarpCorners(frame.a,frame.b,p,frame.d))
        except:
            refused = True
        assert refused
    print("Perspective inverse, projected support, extreme coordinates and winding passed")
