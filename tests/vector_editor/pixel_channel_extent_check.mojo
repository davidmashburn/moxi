"""Check sparse channel extents against direct pixel coverage, including inversions."""
from std.time import perf_counter_ns
from moxi.pixel_channel import ChannelRef, PixelChannel, LIMIT, MAX_CHANNEL_TILES, SIDE
from moxi.pixel_marquee import ADD, PixelMarquee
from moxi.pixel_mask import LayerMask
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_tiles import PixelPlane
from moxi.pixel_transform import crop_bounds
from moxi.pixel_channel_extent import ChannelBounds, channel_bounds


def compare(channel: ChannelRef) raises:
    ref data = channel._data.value()[]
    var box = ChannelBounds(data.width,data.height,0,0)
    for y in range(data.height):
        for x in range(data.width):
            if channel.coverage(x,y,0):
                box.left = min(box.left,x)
                box.top = min(box.top,y)
                box.right = max(box.right,x+1)
                box.bottom = max(box.bottom,y+1)
    if not box.active():
        box = ChannelBounds(0,0,0,0)
    assert channel_bounds(channel) == box


def sample(w: Int, h: Int, full: Bool, soft: Bool, margin: Int) raises:
    var data = PixelChannel(w,h,full)
    var row = List[UInt32](length=SIDE,fill=0)
    for y in range(h):
        for x in range(0,w,SIDE):
            for i in range(min(w-x,SIDE)):
                var inside = margin <= x+i < w-margin and margin <= y < h-margin
                var kind = (x+i+33*y)%7
                row[i] = 0
                if inside and kind:
                    row[i] = UInt32(1 if soft and kind <= 3 else 255)
            assert data.try_row(x,y,row)
    var channel = ChannelRef(data^)
    compare(channel)
    channel.base = not channel.base
    compare(channel)


def check_frame() raises:
    var data = PixelChannel(95,80,False)
    data.add(0,8,2)
    data.add(64,66,4)
    var region = PixelMarquee.from_channel(data^,11,-6)
    assert region.frame_bounds() == (12.0,2.0,78.0,61.0)
    assert region.coverage(12,2) == 255 and region.coverage(11,2) == 0
    var local = region.local(11,-6)
    assert local.frame_bounds() == (1.0,8.0,67.0,67.0)
    var mask = LayerMask(local.channel)
    assert mask.selection(11,-6).frame_bounds() == region.frame_bounds()
    assert mask.inverted().selection(0,0).frame_bounds() == (0.0,0.0,95.0,80.0)
    region.feather = 3
    assert region.frame_bounds() == (9.0,-1.0,81.0,64.0)
    var pair = region.combined(local,ADD)
    var none = (0.0,0.0,0.0,0.0)
    assert pair.frame_bounds() == none
    assert pair.part(0).frame_bounds() == region.frame_bounds()
    assert pair.local(-11,6).part(1).frame_bounds() == region.frame_bounds()
    region.inverted = True
    assert region.frame_bounds() == none
    var empty = PixelMarquee.from_channel(PixelChannel(100,100,False),40,50,4)
    assert empty.frame_bounds() == none


def check_crop() raises:
    var plane = PixelPlane(95,80,1048576)
    var data = PixelChannel(95,80,False)
    data.add(0,8,2)
    data.add(64,66,4)
    var region = PixelMarquee.from_channel(data^,11,-6)
    var local = region.local(11,-6)
    var box = crop_bounds(plane,local)
    assert (box.x,box.y,box.right,box.bottom) == (1,8,67,67)
    # Prove the same bounds would be eligible as a plain rectangle.
    plane.begin()
    plane.put(1,8,0x214263FF)
    assert plane.commit()
    assert PixelPattern(plane,PixelMarquee(0,0,95,80,False,False)).active()
    var rejected = False
    try:
        _ = PixelPattern(plane,local)
    except:
        rejected = True
    assert rejected
    region.feather = 3
    # A layer moved right and up under the fixed page selection.
    box = crop_bounds(plane,region.local(20,-24))
    assert (box.x,box.y,box.right,box.bottom) == (0,23,61,80)
    var outside = crop_bounds(plane,region.local(-500,0))
    assert outside.right <= outside.x
    assert not region.combined(local,ADD).can_crop()
    region.inverted = True
    assert not region.can_crop()
    assert not PixelMarquee.from_channel(PixelChannel(7,7,False),0,0,1).can_crop()


def main() raises:
    check_frame()
    check_crop()
    assert not channel_bounds(ChannelRef()).active()
    for full in [True,False]:
        for soft in [True,False]:
            for margin in [0,1,63,64,65]:
                sample(1,1,full,soft,margin)
                sample(64,65,full,soft,margin)
                sample(197,133,full,soft,margin)
                sample(130,195,full,soft,margin)
    # Fully stored outer rows and columns surround missing interior tiles.
    var ring = PixelChannel(259,199,True)
    for y in range(199):
        for x in range(0,259,SIDE):
            if y < SIDE or y >= 192 or x == 0 or x >= 192:
                ring.add(x,y,~UInt64(0))
    assert channel_bounds(ChannelRef(ring^)) == ChannelBounds(64,64,192,192)
    var sparse = PixelChannel(LIMIT,LIMIT,False)
    sparse.add(LIMIT-SIDE,LIMIT-2,UInt64(1) << 63)
    sparse.add(SIDE,65,2)
    var ch = ChannelRef(sparse^)
    assert channel_bounds(ch) == ChannelBounds(65,65,LIMIT,LIMIT-1)
    ch.base = True
    assert channel_bounds(ch) == ChannelBounds(0,0,LIMIT,LIMIT)
    # A narrow strip may have thousands of fully stored, unselected rows
    # before the first absent tile. No allocation should scale with the page.
    var strip = PixelChannel(1,LIMIT,True)
    for y in range(MAX_CHANNEL_TILES*SIDE):
        strip.add(0,y,1)
    var tall = ChannelRef(strip^)
    var start = perf_counter_ns()
    var result = channel_bounds(tall)
    assert result == ChannelBounds(0,MAX_CHANNEL_TILES*SIDE,1,LIMIT)
    print("Measured",tall.tiles(),"stored tiles in",Float64(perf_counter_ns()-start)/1e6,"ms")
    print("Passed sparse, full, inverted, soft and partial-edge channel extents")
