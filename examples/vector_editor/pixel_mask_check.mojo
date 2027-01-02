"""Freeze once in layer coordinates and project without changing the source."""
from moxi.pixel_channel import ChannelRef, PixelChannel, SIDE, LIMIT
from moxi.pixel_marquee import PixelMarquee, SUBTRACT
from moxi.pixel_lasso import MaskRow
from moxi.pixel_mask import LayerMask
from moxi.pixel_morphology import SelectionFilter, SNAPSHOT


def freeze(region: PixelMarquee, w: Int, h: Int) raises -> LayerMask:
    var op = SelectionFilter(region,w,h,SNAPSHOT,0)
    var calls = 0
    while not op.advance(13):
        calls += 1
        assert calls < 1024
    var image = op^.finish()
    assert not image.feather and image.count() == 1
    return LayerMask(image.channel)


def color(x: Int, y: Int) -> UInt32:
    return 0x46398500 | UInt32((x*13+y*29)%256)


def compare(mask: LayerMask, source: PixelMarquee, w: Int, h: Int) raises:
    assert mask.present() and mask.enabled and mask.fits(w,h) and not mask.fits(h,w)
    var reselected = mask.selection(-7,91)
    assert not reselected.coverage(-8,91) and not reselected.coverage(w-7,91+h//2)
    var hidden = LayerMask(mask.channel,False)
    assert hidden != mask and hidden.selection(-7,91) == reselected
    var input = List[UInt8]()
    var output = List[UInt8]()
    var packed = List[UInt32](length=w,fill=0)
    for top in range(0,h,SIDE):
        for left in range(0,w,SIDE):
            input.clear()
            for j in range(SIDE):
                for i in range(SIDE):
                    var v = color(left+i,top+j) if left+i < w and top+j < h else UInt32(0)
                    for shift in range(24,-1,-8):
                        input.append(UInt8((v >> UInt32(shift)) & 255))
            var before = input.copy()
            hidden.project_tile(left,top,input,output)
            assert output == input
            LayerMask().project_tile(left,top,input,output)
            assert output == input
            mask.project_tile(left,top,input,output)
            assert input == before and len(output) == len(input)
            for y in range(top,top+SIDE):
                if y < h:
                    for x in range(w):
                        packed[x] = color(x,y)
                    hidden.project_span(0,y,w,packed)
                    for x in range(w):
                        assert packed[x] == color(x,y)
                    for i in range(w-5):
                        packed[i] = color(i+5,y)
                    mask.project_span(5,y,w-5,packed)
                    assert packed[w-5] == color(w-5,y)
                for x in range(left,left+SIDE):
                    var at = ((y-top)*SIDE+x-left)*4
                    for k in range(3):
                        assert output[at+k] == input[at+k]
                    if x >= w or y >= h:
                        assert not output[at+3]
                        continue
                    var a = Int(source.coverage(x,y))
                    assert a == Int(reselected.coverage(x-7,y+91))
                    var expected = (Int(color(x,y) & 255)*a+127)//255
                    assert Int(output[at+3]) == expected
                    if x >= 5:
                        var sample = packed[x-5]
                        assert sample == (0x46398500 | UInt32(expected))


def mixed() raises:
    var region = PixelMarquee(30.25,-17,156.5,84,True,False,4)
    var cut = PixelMarquee(42,0,68.5,30,False,False)
    var shape = region.combined(cut,SUBTRACT).local(15,-9)
    var mask = freeze(shape,137,83)
    assert mask.payload_bytes() and mask.payload_bytes() <= 6*4096
    compare(mask,shape,137,83)
    var hard = PixelMarquee(3,0,113,80,False,False)
    var binary = freeze(hard,137,83)
    assert binary.payload_bytes() == 4*512
    compare(binary,hard,137,83)
    var full = PixelMarquee(-4,-1,137,84,False,False)
    var solid = freeze(full,137,83)
    assert not solid.payload_bytes()
    compare(solid,full,137,83)
    full.inverted = True
    var blank = freeze(full,137,83)
    assert not blank.payload_bytes() and blank != solid and blank != LayerMask()
    compare(blank,full,137,83)


def inverse() raises:
    var data = PixelChannel(137,83,True)
    data.add(64,65,UInt64(0b101))
    var values = List[UInt32](length=64,fill=255)
    for i in range(64):
        values[i] = UInt32(i*4)
    assert data.try_row(0,63,values)
    var negative = PixelMarquee.from_channel(data^,0,0)
    compare(LayerMask(negative.channel),negative,137,83)
    var original = LayerMask(negative.channel)
    var inverted = original.inverted()
    assert inverted != original and inverted.inverted() == original
    negative.inverted = True
    compare(inverted,negative,137,83)
    var selected = inverted.selection(0,0)
    assert selected.coverage(-1,0) == 0 and selected.coverage(137,0) == 0
    assert inverted.channel.uniform(64,65,65,66) == 255
    assert inverted.channel.uniform(65,65,66,66) == 0
    assert inverted.channel.uniform(64,65,66,66) == -1
    var row = MaskRow(0)
    for r in [0,1,9,63,64]:
        for y in [-1,0,62,65,83]:
            for x in [-2,22,125]:
                inverted.channel._row(x,y,r,64,row)
                for j in range(64):
                    assert row[j] == inverted.channel.coverage(x+j,y,r)
    var hole = PixelMarquee(130.25,136.75,161.5,166.25,False,True)
    var mask = freeze(hole,LIMIT,LIMIT)
    assert mask.payload_bytes() == 4096
    var opposite = mask.inverted().selection(0,0)
    assert opposite.coverage(LIMIT-1,LIMIT-1) == 0 and opposite.coverage(130,144) == 191
    var saved = mask.selection(0,0)
    assert saved.coverage(0,0) == 255 and saved.coverage(LIMIT-1,LIMIT-1) == 255
    assert saved.coverage(130,144) == 64 and saved.coverage(131,144) == 0


def rejection() raises:
    var none = LayerMask()
    assert not none.present() and not none.enabled and not none.payload_bytes()
    var mask = LayerMask(ChannelRef(PixelChannel(64,65,False)))
    var data = List[UInt8](length=SIDE*SIDE*4,fill=0)
    var dest = List[UInt8]()
    var row = List[UInt32](length=64,fill=0)
    for i in range(9):
        var refused = False
        try:
            if i == 0:
                _ = none.selection(0,0)
            elif i == 1:
                _ = LayerMask(ChannelRef())
            elif i < 5:
                mask.project_tile(-64 if i == 2 else 1 if i == 3 else 64,0,data,dest)
            elif i == 5:
                mask.project_tile(0,0,List[UInt8](),dest)
            elif i == 6:
                mask.project_span(1,0,64,row)
            elif i == 7:
                mask.project_span(0,65,64,row)
            else:
                _ = SelectionFilter(PixelMarquee(0,0,10,10,False,False),10,10,SNAPSHOT,1)
        except:
            refused = True
        assert refused


def all_alpha_pairs() raises:
    # Map each of the 65,536 (source alpha, mask weight) pairs to a
    # position in one of sixteen tiles. Include hidden RGB and inversion.
    var source = List[UInt8](length=SIDE*SIDE*4,fill=0)
    var dest = List[UInt8](length=SIDE*SIDE*4+7,fill=19)
    var row = List[UInt32](length=SIDE,fill=0)
    for i in range(len(source)):
        source[i] = UInt8((i*53+i//29)%256)
    for group in range(16):
        var channel = PixelChannel(SIDE,SIDE,False)
        for y in range(SIDE):
            for x in range(SIDE):
                var pos = y*SIDE+x
                row[x] = UInt32(pos%256)
                source[4*pos+3] = UInt8(group*16+pos//256)
            assert channel.try_row(0,y,row)
        var mask = LayerMask(ChannelRef(channel^))
        var before = source.copy()
        for flip in range(2):
            mask.project_tile(0,0,source,dest)
            assert len(dest) == len(source) and source == before
            for i in range(SIDE*SIDE):
                var weight = i%256 if not flip else 255-i%256
                assert Int(dest[i*4+3]) == (Int(source[i*4+3])*weight+127)//255
                for c in range(3):
                    assert dest[4*i+c] == source[4*i+c]
            mask = mask.inverted()


def binary_rows() raises:
    # Exercise all byte patterns in every position across a 64-bit row.
    var source = List[UInt8](length=SIDE*SIDE*4,fill=0)
    var dest = List[UInt8]()
    for i in range(len(source)):
        source[i] = UInt8(1+(i*17+i//31)%255)
    for group in range(4):
        var channel = PixelChannel(SIDE,SIDE,False)
        for y in range(SIDE):
            var bits = UInt64(0)
            for pos in range(8):
                bits |= UInt64((group*SIDE+y+pos*37)%256) << UInt64(8*pos)
            channel.add(0,y,bits)
        var mask = LayerMask(ChannelRef(channel^))
        for flip in range(2):
            mask.project_tile(0,0,source,dest)
            for y in range(SIDE):
                for x in range(SIDE):
                    var pattern = (group*SIDE+y+x//8*37)%256
                    var keep = ((pattern >> (x%8)) & 1) ^ flip
                    var pos = 4*(y*SIDE+x)
                    assert Int(dest[pos+3]) == keep*Int(source[pos+3])
                    for c in range(3):
                        assert dest[pos+c] == source[pos+c]
            mask = mask.inverted()


def main() raises:
    all_alpha_pairs()
    binary_rows()
    mixed()
    inverse()
    rejection()
    print("Layer mask snapshots, projection, hidden RGB, offsets and sparse bounds passed")
