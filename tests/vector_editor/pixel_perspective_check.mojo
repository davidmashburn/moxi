"""Cross-check a clone translation against an independently projected grid."""
from moxi.pixel_lasso import PixelVertex
from moxi.pixel_perspective import ClonePlane


def project(u: Float64, v: Float64, offset: Float64) -> PixelVertex:
    var w = 1+0.25*u+0.375*v
    return PixelVertex(offset+(100*u+12*v+16)/w,offset+(32*v-8*u+6)/w)


def grid(offset: Float64) raises:
    var a = project(0,0,offset)
    var b = project(1,0,offset)
    var c = project(1,1,offset)
    var d = project(0,1,offset)
    var dest = project(0.75,0.125,offset)
    var source = project(0.25,0.5,offset)
    for surface in [ClonePlane(a,b,c,d),ClonePlane(c,b,a,d),ClonePlane(d,a,b,c)]:
        var shift = surface.shift(source,dest)
        for j in range(-4,18):
            for i in range(-4,18):
                var u = Float64(i)/16
                var v = Float64(j)/16
                var p = project(u,v,offset)
                var expected = project(u-0.5,v+0.375,offset)
                var ok,x,y = shift.map(p.x,p.y)
                assert ok and abs(x-expected.x) < 1e-7 and abs(y-expected.y) < 1e-7


def horizon() raises:
    # At y=100 the two sides meet. The visible half-plane is below that value.
    var surface = ClonePlane(PixelVertex(0,0),PixelVertex(100,0),PixelVertex(75,50),PixelVertex(25,50))
    var origin = PixelVertex(50,0)
    var shift = surface.shift(PixelVertex(50,50),origin)
    var ok,x,y = shift.map(60,0)
    assert ok and x == 55 and y == 50
    var reverse = surface.shift(origin,PixelVertex(50,50))
    for j in [100,101]:
        assert not shift.map(50,Float64(j))[0]
        # Reverse placement reaches infinity at y=0 before crossing
        # the sampled plane, while the brush remains below y=100.
        assert not reverse.map(50,Float64(100-j))[0]
    for i in [0,1]:
        var failed = False
        try:
            var far = PixelVertex(50,101)
            if i:
                _ = surface.shift(origin,far)
            else:
                _ = surface.shift(far,origin)
        except:
            failed = True
        assert failed


def main() raises:
    grid(0)
    grid(1_000_000)
    grid(-1_000_000)
    horizon()
    var a = PixelVertex(0,0)
    var b = PixelVertex(24,0)
    var d = PixelVertex(5,10)
    var surface = ClonePlane(a,b,PixelVertex(29,10),d)
    var shift = surface.shift(PixelVertex(30.5,64.5),PixelVertex(127.5,23.5))
    var ok,x,y = shift.map(130.5,30.5)
    assert ok and x == 33.5 and y == 71.5
    for c in [a,b,d,PixelVertex(-5,10),PixelVertex(3,1),PixelVertex(40,0),PixelVertex(1e20,0)]:
        var failed = False
        try:
            _ = ClonePlane(a,b,c,d)
        except:
            failed = True
        assert failed
    # Despite a large enough signed area, these corners are nearly collinear.
    var thin = PixelVertex(1_000_000,1_000_000.000002)
    var far = PixelVertex(2_250_000,2_250_000.0000015)
    var diagonal = PixelVertex(1_000_000,1_000_000)
    for i in range(2):
        var rejected = False
        try:
            if i:
                _ = ClonePlane(a,diagonal,far,thin)
            else:
                _ = ClonePlane(diagonal,far,thin,a)
        except:
            rejected = True
        assert rejected
    print("Perspective clone grid, reversed winding, offsets, affine limit and horizon checks passed")
