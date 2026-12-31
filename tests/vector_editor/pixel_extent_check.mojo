"""Boundary edits change the frame without resampling stored pixels or masks."""
import moxi.pixel_transform as turns
from moxi.pixel_tiles import PixelPlane, TileBounds, MAX_SIDE, TILE_BYTES
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import ChannelRef, PixelChannel
from moxi.pixel_effects import LayerEffects, PixelEffects, PixelEffect
from moxi.pixel_adjustment import NEGATIVE


comptime BUDGET = 32*TILE_BYTES


def resize(source: PixelPlane, box: TileBounds, budget: Int = BUDGET) raises -> PixelPlane:
    var op = turns.PixelTransform(source,turns.BOUNDARY,budget,box)
    assert op.dx == box.x and op.dy == box.y
    var calls = 0
    while not op.advance(source,1):
        calls += 1
        assert calls <= 5*(source.tile_count()+source.mask.channel.tiles())+1
    return op^.finish()


def compare(inverse: Bool) raises:
    var source = PixelPlane(131,75,BUDGET)
    var channel = PixelChannel(131,75,False)
    var row = List[UInt32](length=64,fill=0)
    source.begin()
    for y in range(source.height):
        for x in range(0,source.width,64):
            for i in range(min(64,source.width-x)):
                var u = x+i
                row[i] = UInt32((3*u+7*y+2)%256)
                if u < 64 or y >= 64:
                    source.put(u,y,UInt32((u+1)<<24 | y<<16 | (u+y)%256))
            channel.add_alpha(x,y,row)
    assert source.commit()
    var mask = LayerMask(ChannelRef(channel^),not inverse)
    source.install_mask(mask.inverted() if inverse else mask)
    var stack = PixelEffects()
    stack.append(PixelEffect(NEGATIVE,100))
    source.install_effects(LayerEffects(stack))
    for box in [TileBounds(-7,-23,156,92),TileBounds(19,-1,99,67),TileBounds(-64,-64,192,128),
                TileBounds(1,1,132,76),TileBounds(-8,17,60,99),TileBounds(131,4,200,71)]:
        var result = resize(source,box)
        assert result.width == box.right-box.x and result.height == box.bottom-box.y
        assert result.mask.enabled == source.mask.enabled and result.effects == source.effects
        assert result.mask.fits(result.width,result.height)
        for y in range(result.height):
            for x in range(result.width):
                var u = x+box.x
                var v = y+box.y
                var inside = source.contains(u,v)
                var expected = source.sample(u,v) if inside else UInt32(0)
                var weight = UInt8(255 if inverse else 0)
                if inside:
                    weight = source.mask.channel.coverage(u,v,0)
                assert result.sample(x,y) == expected
                assert result.mask.channel.coverage(x,y,0) == weight
        if box.x == source.width:
            assert not result.tile_count() and not result.mask.channel.tiles()


def sparse() raises:
    var source = PixelPlane(MAX_SIDE,128,BUDGET)
    source.begin()
    # A negative source column in tile row 1 must not read the last
    # column of tile row 0, even on a layer as wide as the key stride.
    source.put(MAX_SIDE-1,0,0xDECAFB00)
    source.put(0,64,0x12345678)
    assert source.commit()
    var box = TileBounds(-1,0,MAX_SIDE-1,MAX_SIDE)
    var large = resize(source,box,TILE_BYTES)
    assert large.tile_count() == 1 and large.sample(0,64) == 0
    assert large.sample(1,64) == 0x12345678
    var clipped = resize(source,TileBounds(MAX_SIDE-1,0,MAX_SIDE+66,65),TILE_BYTES)
    assert clipped.tile_count() == 1 and clipped.sample(0,0) == 0xDECAFB00
    assert clipped.sample(1,0) == 0
    var op = turns.PixelTransform(source,turns.BOUNDARY,TILE_BYTES-1,box)
    var failed = False
    try:
        while not op.advance(source,1):
            pass
    except:
        failed = True
    assert failed
    failed = False
    try:
        _ = op^.finish()
    except:
        failed = True
    assert failed and source.tile_count() == 2

    var blank = PixelPlane(1,1,0)
    var full = resize(blank,TileBounds(-17,-23,MAX_SIDE-17,MAX_SIDE-23),0)
    assert full.width == MAX_SIDE and full.height == MAX_SIDE and not full.payload_bytes()
    for bad in [TileBounds(0,0,1,1),TileBounds(2,0,2,1),TileBounds(-MAX_SIDE-1,0,-1,1),
                TileBounds(0,0,1,MAX_SIDE+1),TileBounds(0,MAX_SIDE+1,1,MAX_SIDE+2)]:
        failed = False
        try:
            _ = resize(blank,bad)
        except:
            failed = True
        assert failed


def main() raises:
    compare(False)
    compare(True)
    sparse()
    print("Passed sparse layer bounds, clipped seams, linked masks, effects, exact budgets and rollback")
