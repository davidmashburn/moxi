"""Paint sparse mask tiles without changing any existing frozen snapshot."""
from std.memory import Pointer
from moxi.pixel_channel import PixelChannel, ChannelRef, SIDE, LIMIT, MAX_CHANNEL_TILES
from moxi.pixel_mask import LayerMask
from moxi.pixel_mask_paint import MaskPaint, MaskDelta, painted


def point(width: Int, x: Int, amount: Int) raises -> ChannelRef:
    var stroke = PixelChannel(width,1,False)
    var row = List[UInt32](length=SIDE,fill=0)
    row[x%SIDE] = UInt32(amount)
    stroke.add_alpha(x//SIDE*SIDE,0,row)
    return ChannelRef(stroke^)


def complete(mask: LayerMask, stroke: ChannelRef, reveal: Bool, budget: Int = 4096) raises -> MaskDelta:
    var brush = MaskPaint(mask,stroke,reveal,budget)
    while not brush.advance(1):
        pass
    return brush^.finish(mask)


def edges(inverted: Bool) raises:
    var initial = PixelChannel(131,1,False)
    initial.add(0,0,1)
    initial.add(128,0,4)
    var mask = LayerMask(ChannelRef(initial^))
    if inverted:
        mask = mask.inverted()
    var saved = mask
    var first = mask.selection(3,-2)
    var soft = point(131,130,128)
    var delta = complete(mask,soft,inverted)
    assert delta.count() == 1 and delta.payload_bytes() == 4096
    delta.exchange(mask)
    assert mask.payload_bytes() == 4608 and delta.payload_bytes() == 512
    var before = UInt8(0) if inverted else UInt8(255)
    var after = UInt8(128) if inverted else UInt8(127)
    assert mask.channel.coverage(130,0,0) == after
    assert mask.channel.coverage(0,0,0) == before
    assert first.channel.coverage(130,0,0) == before
    assert saved.channel.coverage(130,0,0) == before
    ref old = saved.channel._data.value()[]
    ref new = mask.channel._data.value()[]
    assert Pointer(to=old._tiles[0][]) == Pointer(to=new._tiles[0][])
    assert Pointer(to=old._tiles[2][]) != Pointer(to=new._tiles[2][])
    var snapshot = mask
    delta.exchange(mask)
    assert mask.payload_bytes() == 1024 and delta.payload_bytes() == 4096
    assert mask.channel.coverage(130,0,0) == before
    assert snapshot.channel.coverage(130,0,0) == after
    delta.exchange(mask)
    var hard = point(131,130,255)
    var erase = complete(mask,hard,inverted,0)
    erase.exchange(mask)
    assert mask.payload_bytes() == 512 and erase.payload_bytes() == 4096
    assert mask.channel.coverage(130,0,0) == 255-before
    var noop = complete(mask,hard,inverted,0)
    assert not noop.count()
    erase.exchange(mask)
    assert mask.channel.coverage(130,0,0) == after
    var restore = complete(mask,hard,not inverted,512)
    restore.exchange(mask)
    assert mask.payload_bytes() == 1024 and mask.channel.coverage(130,0,0) == before


def limits() raises:
    var mask = LayerMask(ChannelRef(PixelChannel(LIMIT,LIMIT,True)))
    var stroke = PixelChannel(LIMIT,LIMIT,False)
    stroke.add(0,0,1)
    stroke.add(LIMIT-SIDE,LIMIT-1,UInt64(1)<<63)
    var ink = ChannelRef(stroke^)
    for failure in range(3):
        var paint = MaskPaint(mask,ink,False,1023 if failure == 0 else 1024)
        assert not paint.advance(1)
        var rejected = False
        try:
            if failure != 1:
                _ = paint.advance(1)
            _ = paint^.finish(mask.inverted() if failure == 2 else mask)
        except:
            rejected = True
        assert rejected and not mask.payload_bytes()
    var delta = complete(mask,ink,False,1024)
    delta.exchange(mask)
    assert mask.payload_bytes() == 1024 and not delta.payload_bytes()
    assert not mask.channel.coverage(0,0,0)
    assert not mask.channel.coverage(LIMIT-1,LIMIT-1,0)
    delta.exchange(mask)
    assert not mask.payload_bytes() and delta.payload_bytes() == 1024
    var full = PixelChannel(LIMIT,1,False)
    for i in range(MAX_CHANNEL_TILES):
        full.add(i*SIDE,0,1)
    mask = LayerMask(ChannelRef(full^))
    var refused = False
    try:
        _ = complete(mask,point(LIMIT,LIMIT-1,255),True)
    except:
        refused = True
    assert refused and mask.channel.tiles() == MAX_CHANNEL_TILES


def main() raises:
    for x in range(256):
        for w in range(256):
            assert painted(UInt8(x),UInt8(w),False) == UInt8((x*(255-w)+127)//255)
            assert painted(UInt8(x),UInt8(w),True) == 255-painted(UInt8(255-x),UInt8(w),False)
    edges(False)
    edges(True)
    limits()
    print("Sparse mask paint, shared snapshots, polarity, compaction, reversal and budgets passed")
