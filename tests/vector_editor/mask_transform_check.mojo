"""Coverage geometry must match alpha geometry, including at clipped seams."""
import moxi.pixel_transform as turns
from moxi.pixel_tiles import PixelPlane, TileBounds, MAX_SIDE, TILE_BYTES
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import ChannelRef, PixelChannel


comptime BUDGET = 8 << 20


def transform(source: PixelPlane, kind: Int, width: Int, height: Int) raises -> PixelPlane:
    var op = turns.PixelTransform(source,kind,BUDGET,TileBounds(17,6,194,68),width,height)
    var calls = 0
    while not op.advance(source,1):
        calls += 1
        assert calls < 1024
    return op^.finish()


def compare(original: PixelPlane, reference: PixelPlane, kind: Int, width: Int = 0, height: Int = 0) raises:
    var result = transform(original,kind,width,height)
    var expected = transform(reference,kind,width,height)
    assert result.mask.present() and result.mask.fits(result.width,result.height)
    assert result.mask.enabled == original.mask.enabled
    assert result.width == expected.width and result.height == expected.height
    for y in range(result.height):
        for x in range(result.width):
            assert result.mask.channel.coverage(x,y,0) == UInt8(expected.sample(x,y) & 255)


def check(inverse: Bool) raises:
    var original = PixelPlane(197,73,BUDGET)
    var reference = PixelPlane(197,73,BUDGET)
    var channel = PixelChannel(197,73,False)
    original.begin()
    reference.begin()
    # Mask details in completely empty regions must survive for later paint.
    original.put(196,72,0xDECAFB00)
    var row = List[UInt32](length=64,fill=0)
    for y in range(73):
        for left in range(0,197,64):
            for i in range(min(64,197-left)):
                var x = left+i
                var v = UInt32(0)
                if x < 66 and y < 71:
                    v = UInt32((x*113+y*41)%256)
                elif x >= 130 and (x+y)%5 == 0:
                    v = 255
                row[i] = v
                reference.put(x,y,0x33333300 | (255-v if inverse else v))
            channel.add_alpha(left,y,row)
    assert original.commit() and reference.commit()
    var mask = LayerMask(ChannelRef(channel^),not inverse)
    original.install_mask(mask.inverted() if inverse else mask)
    for kind in range(turns.FLIP_X,turns.CROP+1):
        compare(original,reference,kind)
    for mode in [turns.SMOOTH,turns.NEAREST]:
        compare(original,reference,mode,1,1)
        compare(original,reference,mode,19,311)
        compare(original,reference,mode,901,3)
        compare(original,reference,mode,49,18)
        compare(original,reference,mode,221,39)
        compare(original,reference,mode,482,292)
    assert original.sample(196,72) == 0xDECAFB00
    assert original.mask.enabled == (not inverse)


def sparse() raises:
    var source = PixelPlane(MAX_SIDE,MAX_SIDE,BUDGET)
    var channel = PixelChannel(MAX_SIDE,MAX_SIDE,True)
    channel.add(MAX_SIDE-64,MAX_SIDE-1,UInt64(1)<<63)
    source.install_mask(LayerMask(ChannelRef(channel^)))
    source.begin()
    source.put(3,7,0x102030FF)
    assert source.commit()
    var op = turns.PixelTransform(source,turns.RIGHT,TILE_BYTES+512)
    assert not op.advance(source,1)
    assert op.advance(source,1)
    var turned = op^.finish()
    assert turned.mask.channel.tiles() == 1 and turned.tile_count() == 1
    assert turned.sample(MAX_SIDE-8,3) == 0x102030FF
    assert turned.mask.channel.coverage(0,MAX_SIDE-1,0) == 0
    assert turned.mask.channel.coverage(1,MAX_SIDE-1,0) == 255
    var half = transform(source,turns.SMOOTH,MAX_SIDE//2,MAX_SIDE//2)
    assert half.mask.channel.tiles() == 1
    assert half.mask.channel.coverage(MAX_SIDE//2-1,MAX_SIDE//2-1,0) == 191
    for budget in [511,TILE_BYTES+511]:
        var failed = False
        var short = turns.PixelTransform(source,turns.LEFT,budget)
        try:
            while not short.advance(source,1):
                pass
        except:
            failed = True
        assert failed and source.mask.enabled and source.tile_count() == 1
        failed = False
        try:
            _ = short^.finish()
        except:
            failed = True
        assert failed


def trim() raises:
    var source = PixelPlane(132,5,BUDGET)
    source.begin()
    for x in range(132):
        source.put(x,2,0x102030FF)
    assert source.commit()
    var channel = PixelChannel(132,5,False)
    channel.add(0,2,UInt64(1)<<63)
    channel.add(128,2,2)
    source.install_mask(LayerMask(ChannelRef(channel^)))
    var scan = turns.PixelTrim(source)
    while not scan.advance(source,1):
        pass
    var bounds = scan.bounds()
    assert bounds.x == 63 and bounds.right == 130 and bounds.y == 2 and bounds.bottom == 3
    var op = turns.PixelTransform(source,turns.CROP,BUDGET,bounds)
    while not op.advance(source,1):
        pass
    var result = op^.finish()
    assert result.width == 67 and result.height == 1
    assert result.mask.channel.coverage(0,0,0) == 255
    assert result.mask.channel.coverage(65,0,0) == 0
    assert result.mask.channel.coverage(66,0,0) == 255
    assert result.sample(65,0) == 0x102030FF


def thumbnails() raises:
    # The center can be read before the scheduler visits its source key.
    # Coverage and color must each be scheduled once, even at the same key.
    var width = 256*64
    var source = PixelPlane(width,64,BUDGET)
    var channel = PixelChannel(width,64,False)
    source.begin()
    for x in range(0,width,64):
        source.put(x,32,UInt32(0x204080FF if x != width//2 else 0xEE3333FF))
        channel.add(x,32,1)
    assert source.commit()
    source.install_mask(LayerMask(ChannelRef(channel^)))
    var tiny = turns.PixelTransform(source,turns.NEAREST,BUDGET,width=1,height=1)
    assert not tiny.advance(source,1)
    assert tiny.advance(source,1)
    var single = tiny^.finish()
    assert single.mask.channel.coverage(0,0,0) == 255
    assert single.sample(0,0) == 0xEE3333FF

    # Leave three of four destination tiles empty. The scheduler cannot
    # stop early, but duplicates must consume only bounded batches.
    var sparse = PixelPlane(width*4,64,BUDGET)
    sparse.begin()
    for x in range(0,width,64):
        sparse.put(x,32,0x204080FF)
    assert sparse.commit()
    var op = turns.PixelTransform(sparse,turns.NEAREST,BUDGET,width=256,height=1)
    var calls = 0
    while True:
        var start = op._cursor
        var done = op.advance(sparse,1)
        # This quarter-filled fixture cannot trigger full-grid early exit.
        assert 0 <= op._cursor-start <= 64
        calls += 1
        assert calls <= 6
        if done:
            break
    var part = op^.finish()
    assert part.tile_count() == 1
    for x in range(256):
        assert part.sample(x,0) == UInt32(0x204080FF if x < 64 else 0)


def distant_taps(inverse: Bool) raises:
    # Two 64-pixel spans and one short tail. The middle tile has no
    # color, but the disabled mask still has fractional samples there.
    var source = PixelPlane(1300,3,BUDGET)
    var channel = PixelChannel(1300,3,False)
    var row = List[UInt32](length=64,fill=0)
    source.begin()
    for left in range(0,1300,64):
        for i in range(min(64,1300-left)):
            var x = left+i
            row[i] = UInt32(x%251)
            if x < 640 or x >= 1280:
                source.put(x,1,UInt32(x)<<8)
        channel.add_alpha(left,1,row)
    assert source.commit()
    var mask = LayerMask(ChannelRef(channel^),False)
    source.install_mask(mask.inverted() if inverse else mask)
    source.begin()
    source.put(5,1,0xFFFFFFFF)
    var job = turns.PixelTransform(source,turns.NEAREST,BUDGET,width=130,height=1)
    assert not job._gather
    while not job.advance(source,1):
        pass
    var result = job^.finish()
    assert not result.mask.enabled
    for i in range(130):
        var x = i*10+5
        var v = x%251
        assert result.sample(i,0) == UInt32(x<<8 if i < 64 or i >= 128 else 0)
        assert result.mask.channel.coverage(i,0,0) == UInt8(255-v if inverse else v)
    source.cancel()


def main() raises:
    check(False)
    check(True)
    distant_taps(False)
    distant_taps(True)
    thumbnails()
    trim()
    sparse()
    print("Linked layer mask orientation, crop, soft scale, sparse seams and limits passed")
