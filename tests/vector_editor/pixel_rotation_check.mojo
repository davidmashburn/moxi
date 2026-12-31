"""Compare tiled rotations and shears to floating-point pixel-center sampling."""
from std.math import sin, cos, ceil, floor
import moxi.pixel_transform as turns
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import PixelChannel, ChannelRef


comptime BUDGET = 8 << 20


def rotate(source: PixelPlane, degrees: Int, nearest: Bool = False, batch: Int = 1,
           shear: Int = 0, vertical: Bool = False) raises -> PixelPlane:
    var mode = turns.ROTATE_NEAREST if nearest else turns.ROTATE
    if shear:
        if vertical:
            mode = turns.SHEAR_Y_NEAREST if nearest else turns.SHEAR_Y
        else:
            mode = turns.SHEAR_X_NEAREST if nearest else turns.SHEAR_X
    var job = turns.PixelTransform(source,mode,BUDGET,degrees=degrees,shear=shear)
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


def reference(source: PixelPlane, angle: Int, shear: Int = 0, vertical: Bool = False) raises:
    var result = rotate(source,angle,False,1,shear,vertical)
    var nearest = rotate(source,angle,True,7,shear,vertical)
    var radians = Float64(angle)*3.141592653589793/180.0
    var c = cos(radians)
    var s = sin(radians)
    var w = Float64(source.width)
    var h = Float64(source.height)
    if shear:
        assert result.width == source.width+(0 if vertical else abs(shear))
        assert result.height == source.height+(abs(shear) if vertical else 0)
    else:
        assert result.width == Int(ceil(w*abs(c)+h*abs(s)))
        assert result.height == Int(ceil(w*abs(s)+h*abs(c)))
    assert not result.mask.enabled and result.mask.channel.base
    for y in range(result.height):
        for x in range(result.width):
            var dx = Float64(x)+0.5-Float64(result.width)*0.5
            var dy = Float64(y)+0.5-Float64(result.height)*0.5
            var u = c*dx+s*dy+(w-1)*0.5
            var v = c*dy-s*dx+(h-1)*0.5
            if vertical:
                v -= Float64(shear)*dx/w
            else:
                u += Float64(shear)*dy/h
            var ix = Int(floor(u+0.5))
            var iy = Int(floor(v+0.5))
            # Verify shear ties too, using exact integer reference indices.
            if shear:
                if vertical:
                    iy = y+(-abs(shear)*source.width-(2*x+1-source.width)*shear+source.width)//(2*source.width)
                else:
                    ix = x+(-abs(shear)*source.height+(2*y+1-source.height)*shear+source.height)//(2*source.height)
            if shear or (abs(u+0.5-Float64(ix)) > 1e-8 and abs(v+0.5-Float64(iy)) > 1e-8 and (
                    abs(u-0.5-Float64(ix)) > 1e-8 and abs(v-0.5-Float64(iy)) > 1e-8)):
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
    var skewed = rotate(source,0,True,shear=side)
    assert skewed.width == MAX_SIDE and skewed.height == side
    assert skewed.sample(MAX_SIDE-2,0) == 0xDEADBEFF
    assert skewed.mask.channel.coverage(0,side-1,0) < 255
    assert skewed.tile_count() == 1 and skewed.mask.channel.tiles() == 1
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


def thin_shear() raises:
    var source = PixelPlane(MAX_SIDE,1,BUDGET)
    source.begin()
    source.put(0,0,0x123456FF)
    assert source.commit()
    var channel = PixelChannel(MAX_SIDE,1,False)
    channel.add(MAX_SIDE-64,0,UInt64(1) << 63)
    source.install_mask(LayerMask(ChannelRef(channel^)))
    var result = rotate(source,0,True,shear=MAX_SIDE-1,vertical=True)
    assert result.width == MAX_SIDE and result.height == MAX_SIDE
    assert result.sample(0,0) == 0x123456FF
    assert result.mask.channel.coverage(MAX_SIDE-1,MAX_SIDE-1,0) == 255
    assert not result.mask.channel.base and result.mask.channel.tiles() == 1
    for i in range(2):
        var rejected = False
        try:
            if i:
                _ = turns.PixelTransform(source,turns.SHEAR_Y,BUDGET,degrees=1,shear=1)
            else:
                _ = turns.PixelTransform(source,turns.SHEAR_X,BUDGET,shear=1)
        except:
            rejected = True
        assert rejected


def invalid_shear(source: PixelPlane) raises:
    for displacement in [0,source.height+1,-source.height-1,-9223372036854775808]:
        var rejected = False
        try:
            _ = turns.PixelTransform(source,turns.SHEAR_X,BUDGET,shear=displacement)
        except:
            rejected = True
        assert rejected
    var job = turns.PixelTransform(source,turns.SHEAR_Y,TILE_BYTES-1,shear=-1)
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
    assert failed and source.mask.present()


def main() raises:
    var source = pattern()
    right_angles(source)
    for angle in [-173,-57,1,37,121]:
        reference(source,angle)
    for by in [1,-31,source.height,-source.height]:
        reference(source,0,by)
    for by in [-1,32,source.width,-source.width]:
        reference(source,0,by,True)
    thin_shear()
    invalid_shear(source)
    sparse()
    print("Rotation angles, signed shears, sparse support, coverage, alpha, nearest and budget checks passed")
