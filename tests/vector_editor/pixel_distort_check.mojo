"""Independent trapezoid reference, sparse scheduling and failure atomicity."""
from std.math import floor
import moxi.pixel_transform as turns
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_warp import WarpCorners, WarpPoint
from pixel_rotation_check import pattern, BUDGET


def apply(source: PixelPlane, frame: WarpCorners, nearest: Bool = False) raises -> PixelPlane:
    var kind = turns.WARP_NEAREST if nearest else turns.WARP
    var job = turns.PixelTransform(source,kind,BUDGET,frame=frame)
    var steps = 0
    while not job.advance(source,7 if nearest else 1):
        steps += 1
        assert steps < 128
    return job^.finish()


def reference(source: PixelPlane) raises:
    var frame = WarpCorners(WarpPoint(-15,5),WarpPoint(185,5),WarpPoint(135,105),WarpPoint(35,105))
    var job = turns.PixelTransform(source,turns.WARP,BUDGET,frame=frame)
    assert job.dx == -15 and job.dy == 5
    var result = apply(source,frame)
    var nearest = apply(source,frame,True)
    assert result.width == 200 and result.height == 100
    assert not result.mask.enabled and result.mask.channel.base
    for j in range(result.height):
        for i in range(result.width):
            # x=(200u+100v)/(1+v), y=200v/(1+v), relative to (-15,5).
            var y = Float64(j)+0.5
            var t = y/(200-y)
            var u = 141*((Float64(i)+0.5)*(1+t)-100*t)/200
            var v = 76*t
            var ix = Int(floor(u+1e-9))
            var iy = Int(floor(v+1e-9))
            var inside = source.contains(ix,iy)
            assert nearest.sample(i,j) == (source.sample(ix,iy) if inside else UInt32(0))
            var expected = source.mask.channel.coverage(ix,iy,0) if inside else UInt8(255)
            assert nearest.mask.channel.coverage(i,j,0) == expected
            u -= 0.5
            v -= 0.5
            var alpha = Float64(0)
            var coverage = Float64(0)
            for b in range(Int(floor(v)),Int(floor(v))+2):
                for a in range(Int(floor(u)),Int(floor(u))+2):
                    var weight = (1-abs(Float64(a)-u))*(1-abs(Float64(b)-v))
                    if source.contains(a,b):
                        alpha += weight*Float64(source.sample(a,b) & 255)
                    var x = max(0,min(source.width-1,a))
                    var row = max(0,min(source.height-1,b))
                    coverage += weight*Float64(source.mask.channel.coverage(x,row,0))
            var color = result.sample(i,j)
            assert abs(Float64(color & 255)-alpha) < 0.54
            if color & 255:
                assert color >> 8 == 0xFC0084
            if not (-1.0 < u < 141 and -1.0 < v < 76):
                coverage = 255
            assert abs(Float64(result.mask.channel.coverage(i,j,0))-coverage) < 0.54


def colors() raises:
    # Four tiles meet at the output center. Three primaries contribute
    # in a 3:1:2 ratio, while the fourth tap is invisible white.
    var source = PixelPlane(128,128,BUDGET)
    source.begin()
    source.put(63,63,0xFF0000FF)
    source.put(64,63,0x00FF0055)
    source.put(63,64,0x0000FFAA)
    source.put(64,64,0xFFFFFF00)
    assert source.commit()
    var frame = WarpCorners.rectangle(129,129)
    var result = apply(source,frame)
    assert result.sample(64,64) == 0x802B5580
    var nearest = apply(source,frame,True)
    assert nearest.sample(64,64) == 0xFFFFFF00


def flip(source: PixelPlane) raises:
    var f = WarpCorners.rectangle(source.width,source.height)
    var result = apply(source,WarpCorners(f.b,f.a,f.d,f.c))
    for y in range(source.height):
        for x in range(source.width):
            var u = source.width-1-x
            assert result.sample(x,y) == source.sample(u,y)
            assert result.mask.channel.coverage(x,y,0) == source.mask.channel.coverage(u,y,0)


def refuse(source: PixelPlane, frame: WarpCorners, budget: Int) raises:
    var job = turns.PixelTransform(source,turns.WARP,budget,frame=frame)
    for _ in range(2):
        var failed = False
        try:
            while not job.advance(source,1):
                pass
        except:
            failed = True
        assert failed
    var incomplete = False
    try:
        _ = job^.finish()
    except:
        incomplete = True
    assert incomplete


def sparse() raises:
    var layer = PixelPlane(MAX_SIDE,MAX_SIDE,BUDGET)
    layer.begin()
    layer.put(MAX_SIDE-1,0,0xDEADBEFF)
    assert layer.commit()
    var channel = PixelChannel(MAX_SIDE,MAX_SIDE,True)
    channel.add(0,MAX_SIDE-1,1)
    layer.install_mask(LayerMask(ChannelRef(channel^)))
    var frame = WarpCorners.rectangle(MAX_SIDE,MAX_SIDE)
    var result = apply(layer,frame)
    assert result.tile_count() == 1 and result.mask.channel.tiles() == 1
    assert result.sample(MAX_SIDE-1,0) == 0xDEADBEFF
    assert result.mask.channel.coverage(0,MAX_SIDE-1,0) < 255
    refuse(layer,frame,TILE_BYTES-1)
    var tiny = PixelPlane(1,1,BUDGET)
    tiny.begin()
    tiny.put(0,0,0xFFFFFF80)
    assert tiny.commit()
    refuse(tiny,frame,BUDGET)
    assert tiny.sample(0,0) == 0xFFFFFF80
    for mode in [turns.FLIP_X,turns.WARP]:
        var rejected = False
        try:
            if mode == turns.WARP:
                _ = turns.PixelTransform(tiny,mode,BUDGET)
            else:
                _ = turns.PixelTransform(tiny,mode,BUDGET,frame=frame)
        except:
            rejected = True
        assert rejected


def main() raises:
    var source = pattern()
    colors()
    reference(source)
    flip(source)
    sparse()
    print("Perspective colors, linked masks, tile seams, sparse bounds and refusal passed")
