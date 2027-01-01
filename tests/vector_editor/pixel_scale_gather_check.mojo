"""Compare sparse scale slices against direct rational filtering of a dense plane."""
from std.testing import assert_equal
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_SIDE
from moxi.pixel_channel import ChannelRef, PixelChannel
from moxi.pixel_mask import LayerMask
from moxi.pixel_scale_gather import ScaleGather


comptime BUDGET = 8 << 20


def pattern(inverse: Bool) raises -> PixelPlane:
    var plane = PixelPlane(389,133,BUDGET)
    var channel = PixelChannel(plane.width,plane.height,False)
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    plane.begin()
    for y in range(plane.height):
        for left in range(0,plane.width,TILE_SIDE):
            for i in range(min(TILE_SIDE,plane.width-left)):
                var x = left+i
                var a = UInt32((11*x+37*y)%256) if y >= 13 else UInt32(0)
                if not 128 <= x < 256:
                    plane.put(x,y,(UInt32(x+y*19) << 16) | (UInt32(3*x+y) << 8) | a)
                row[i] = UInt32((17*x+7*y)%256) if x >= 64 and y >= 5 else UInt32(0)
            channel.add_alpha(left,y,row)
    assert plane.commit()
    var mask = LayerMask(ChannelRef(channel^),not inverse)
    plane.install_mask(mask.inverted() if inverse else mask)
    return plane^


def weight(s: Int, i: Int, src: Int, dest: Int, nearest: Bool) -> Int:
    if nearest:
        return Int(s == (2*i+1)*src//(2*dest))
    if src >= dest:
        return max(0,min((s+1)*dest,(i+1)*src)-max(s*dest,i*src))
    var center = min((2*src-1)*dest,max(dest,(2*i+1)*src))
    return max(0,2*dest-abs((2*s+1)*dest-center))


def expected(plane: PixelPlane, x: Int, y: Int, w: Int, h: Int, nearest: Bool) raises -> Tuple[UInt32,UInt32]:
    var area = 0
    var coverage = 0
    var mass = 0
    var r = 0
    var g = 0
    var b = 0
    for sy in range(plane.height):
        var wy = weight(sy,y,plane.height,h,nearest)
        if not wy:
            continue
        for sx in range(plane.width):
            var amount = wy*weight(sx,x,plane.width,w,nearest)
            if not amount:
                continue
            var p = plane.sample(sx,sy)
            var a = amount*Int(p & 255)
            area += amount
            mass += a
            r += a*Int(p >> 24)
            g += a*Int((p >> 16) & 255)
            b += a*Int((p >> 8) & 255)
            coverage += amount*Int(plane.mask.channel.coverage(sx,sy,0))
    var color = plane.sample((2*x+1)*plane.width//(2*w),(2*y+1)*plane.height//(2*h))
    if mass:
        color = UInt32((mass+area//2)//area)
        color |= UInt32((r+mass//2)//mass) << 24
        color |= UInt32((g+mass//2)//mass) << 16
        color |= UInt32((b+mass//2)//mass) << 8
    return color,UInt32((coverage+area//2)//area)


def compare(plane: PixelPlane, w: Int, h: Int, nearest: Bool) raises:
    var keys = plane.stored_keys()
    var mask_keys = List[Int]()
    for key in plane.mask.channel._data.value()[]._tiles.keys():
        mask_keys.append(key)
    var rgba = ScaleGather()
    var mask = ScaleGather()
    var pixels = List[UInt32](length=TILE_SIDE,fill=0)
    var coverage = List[UInt32](length=TILE_SIDE,fill=0)
    var yields = 0
    for y in range(0,h,TILE_SIDE):
        for x in range(0,w,TILE_SIDE):
            while not rgba.advance[False](plane,keys,x,y,w,h,nearest):
                yields += 1
                assert yields < 1000
            while not mask.advance[True](plane,mask_keys,x,y,w,h,nearest):
                yields += 1
                assert yields < 1000
            for j in range(min(TILE_SIDE,h-y)):
                rgba.row[False](j,pixels)
                mask.row[True](j,coverage)
                for i in range(min(TILE_SIDE,w-x)):
                    var color, alpha = expected(plane,x+i,y+j,w,h,nearest)
                    assert_equal(pixels[i],color)
                    assert_equal(coverage[i],alpha)
    if w == 17:
        assert yields > 0
    print("PASS",w,h,"nearest",nearest,"white base",plane.mask.channel.base,"yields",yields)


def sparse() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,BUDGET)
    plane.begin()
    for k in range(157):
        plane.put(k*TILE_SIDE,k*TILE_SIDE,0xAABBCCFF)
    plane.put(MAX_SIDE//2,MAX_SIDE//2,0xDECAFB00)
    assert plane.commit()
    var keys = plane.stored_keys()
    var sampler = ScaleGather()
    var pixels = List[UInt32](length=TILE_SIDE,fill=0)
    var calls = 1
    while not sampler.advance[False](plane,keys,0,0,1,1,False):
        calls += 1
        assert calls < 100
    sampler.row[False](0,pixels)
    # Alpha rounds to zero, but its unrounded mass still determines RGB.
    assert_equal(pixels[0],UInt32(0xAABBCC00))
    assert calls > 1
    assert sampler.advance[False](plane,keys,0,0,1,1,True)
    sampler.row[False](0,pixels)
    assert_equal(pixels[0],UInt32(0xDECAFB00))
    # A narrow strip that misses most of the keys still yields on probes.
    assert not sampler.advance[False](plane,keys,0,0,1,MAX_SIDE,False)
    assert sampler.advance[False](plane,keys,0,0,1,MAX_SIDE,False)
    sampler.row[False](0,pixels)
    assert_equal(pixels[0],UInt32(0xAABBCC00))
    print("PASS sparse maximum sides, 1x1 and strip, slices",calls)


def main() raises:
    for flip in range(2):
        var plane = pattern(Bool(flip))
        for mode in range(2):
            compare(plane,17,11,Bool(mode))
            compare(plane,71,3,Bool(mode))
            compare(plane,13,147,Bool(mode))
            compare(plane,405,2,Bool(mode))
    sparse()
