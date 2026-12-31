"""Compare the tiled rotation to floating-point pixel-center sampling."""
from std.math import sin, cos, ceil, floor
import moxi.pixel_transform as turns
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import PixelChannel, ChannelRef


comptime BUDGET = 8 << 20


def rotate(source: PixelPlane, degrees: Int, nearest: Bool = False, batch: Int = 1) raises -> PixelPlane:
    var mode = turns.ROTATE_NEAREST if nearest else turns.ROTATE
    var job = turns.PixelTransform(source,mode,BUDGET,degrees=degrees)
    assert job.dx+job.result.width//2 == source.width//2
    assert job.dy+job.result.height//2 == source.height//2
    var calls = 0
    while not job.advance(source,batch):
        calls += 1
        assert calls < 128
    return job^.finish()


def pattern() raises -> PixelPlane:
    var source = PixelPlane(141,76,BUDGET)
    var channel = PixelChannel(141,76,False)
    var row = List[UInt32](length=64,fill=0)
    source.begin()
    for y in range(source.height):
        for left in range(0,source.width,64):
            for i in range(min(64,source.width-left)):
                var x = left+i
                var alpha = UInt32((x*41+y*93)%256)
                source.put(x,y,0x00FF8800 if not alpha else 0xFC008400 | alpha)
                row[i] = UInt32((x*7+y*11)%256)
            channel.add_alpha(left,y,row)
    assert source.commit()
    source.install_mask(LayerMask(ChannelRef(channel^),False).inverted())
    return source^


def right_angles(source: PixelPlane) raises:
    for angle in [90,-90,180,-180]:
        var result = rotate(source,angle)
        assert result.width == (source.width if abs(angle) == 180 else source.height)
        for y in range(source.height):
            for x in range(source.width):
                var u = source.height-1-y if angle == 90 else y
                var v = x if angle == 90 else source.width-1-x
                if abs(angle) == 180:
                    u = source.width-1-x
                    v = source.height-1-y
                assert result.sample(u,v) == source.sample(x,y)
                assert result.mask.channel.coverage(u,v,0) == source.mask.channel.coverage(x,y,0)


def reference(source: PixelPlane, angle: Int) raises:
    var result = rotate(source,angle)
    var nearest = rotate(source,angle,True,7)
    var radians = Float64(angle)*3.141592653589793/180.0
    var c = cos(radians)
    var s = sin(radians)
    var w = Float64(source.width)
    var h = Float64(source.height)
    assert result.width == Int(ceil(w*abs(c)+h*abs(s)))
    assert result.height == Int(ceil(w*abs(s)+h*abs(c)))
    assert not result.mask.enabled and result.mask.channel.base
    for y in range(result.height):
        for x in range(result.width):
            var dx = Float64(x)+0.5-Float64(result.width)*0.5
            var dy = Float64(y)+0.5-Float64(result.height)*0.5
            var u = c*dx+s*dy+(w-1)*0.5
            var v = c*dy-s*dx+(h-1)*0.5
            var ix = Int(floor(u+0.5))
            var iy = Int(floor(v+0.5))
            # Exact half-cell ties depend on floating-point evaluation order.
            if abs(u+0.5-Float64(ix)) > 1e-8 and abs(v+0.5-Float64(iy)) > 1e-8 and (
                    abs(u-0.5-Float64(ix)) > 1e-8 and abs(v-0.5-Float64(iy)) > 1e-8):
                var inside = source.contains(ix,iy)
                var expected = source.sample(ix,iy) if inside else UInt32(0)
                assert nearest.sample(x,y) == expected
                var mask = source.mask.channel.coverage(ix,iy,0) if inside else UInt8(255)
                assert nearest.mask.channel.coverage(x,y,0) == mask
            var alpha = Float64(0)
            var coverage = Float64(0)
            for j in range(Int(floor(v)),Int(floor(v))+2):
                for i in range(Int(floor(u)),Int(floor(u))+2):
                    var weight = (1-abs(Float64(i)-u))*(1-abs(Float64(j)-v))
                    if source.contains(i,j):
                        alpha += weight*Float64(source.sample(i,j) & 255)
                    var a = max(0,min(source.width-1,i))
                    var b = max(0,min(source.height-1,j))
                    coverage += weight*Float64(source.mask.channel.coverage(a,b,0))
            var color = result.sample(x,y)
            assert abs(Float64(color & 255)-alpha) < 0.54
            if color & 255:
                # No green halo from the invisible samples.
                assert color >> 8 == 0xFC0084
            if u > -1.0 and u < w and v > -1.0 and v < h:
                assert abs(Float64(result.mask.channel.coverage(x,y,0))-coverage) < 0.54


def sparse() raises:
    # 665857^2 - 2*470832^2 = 1. Rounding the sine to a filter
    # coordinate before taking the ceiling adds a whole row and column.
    var close = PixelPlane(470832,470832,BUDGET)
    close.begin()
    close.put(0,0,255)
    assert close.commit()
    var tight = rotate(close,45)
    assert tight.width == 665857 and tight.height == 665857
    var side = MAX_SIDE//2
    var source = PixelPlane(side,side,BUDGET)
    source.begin()
    source.put(side-1,0,0xDEADBEFF)
    assert source.commit()
    var channel = PixelChannel(side,side,True)
    channel.add(0,side-1,1)
    source.install_mask(LayerMask(ChannelRef(channel^)))
    var result = rotate(source,45)
    assert 1 <= result.tile_count() <= 4 and 1 <= result.mask.channel.tiles() <= 4
    var middle = result.height//2
    assert (result.sample(result.width-1,middle) & 255) != 0
    assert result.mask.channel.coverage(0,middle,0) < 255
    var job = turns.PixelTransform(source,turns.ROTATE,TILE_BYTES-1,degrees=45)
    var failed = False
    try:
        while not job.advance(source,1):
            pass
    except:
        failed = True
    assert failed
    failed = False
    try:
        _ = job^.finish()
    except:
        failed = True
    assert failed and source.sample(side-1,0) == 0xDEADBEFF
    var huge = PixelPlane(MAX_SIDE,MAX_SIDE,BUDGET)
    huge.begin()
    huge.put(0,0,255)
    assert huge.commit()
    for angle in [-181,0,181,45]:
        failed = False
        try:
            _ = turns.PixelTransform(huge,turns.ROTATE,BUDGET,degrees=angle)
        except:
            failed = True
        assert failed


def main() raises:
    var source = pattern()
    right_angles(source)
    for angle in [-173,-57,1,37,121]:
        reference(source,angle)
    sparse()
    print("Rotation angles, sparse support, coverage, alpha, nearest and budget checks passed")
