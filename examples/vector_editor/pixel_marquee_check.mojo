"""Compare compound tile decisions with individual pixel masks and sparse paint."""
import moxi.pixel_marquee as modes
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_brush import PixelBrush
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES
from moxi.pixel_transform import crop_bounds


def compare(radius: Int, invert_first: Bool) raises:
    var a = PixelMarquee(3.25,-4.5,71.75,84.25,True,invert_first,radius)
    var b = PixelMarquee(42.5,13.5,162.25,69.75,False,False,radius)
    var c = PixelMarquee(-15.125,32.25,96.5,120.0,True,False,radius)
    var d = PixelMarquee(5.75,-30,130.5,64.25,False,False,radius)
    var pair = a.combined(b,modes.ADD)
    var cut = pair.combined(c,modes.SUBTRACT)
    cut.inverted = True
    var mask = cut.combined(d,modes.INTERSECT)
    var local = mask.local(-17,23)
    assert local.local(17,-23) == mask and pair.count() == 2 and a.count() == 1
    assert mask.part(1) == b and mask.mode(2) == modes.SUBTRACT
    assert mask.count() == 4 and not mask.inverted
    for flip in [False,True]:
        mask.inverted = flip
        local.inverted = flip
        for row in range(-5,14):
            for col in range(-5,19):
                var left = col*11
                var top = row*11
                var tile = mask.uniform(left,top,left+11,top+11)
                for y in range(top,top+11):
                    for x in range(left,left+11):
                        var ab = max(Int(a.coverage(x,y)),Int(b.coverage(x,y)))
                        var abc = max(0,ab-Int(c.coverage(x,y)))
                        var result = min(255-abc,Int(d.coverage(x,y)))
                        if flip:
                            result = 255-result
                        assert tile < 0 or tile == result
                        assert Int(mask.coverage(x,y)) == result
                        assert Int(local.coverage(x+17,y-23)) == result


def main() raises:
    for radius in [0,3,64]:
        compare(radius,False)
        compare(radius,True)
    var first = PixelMarquee(0,0,64,64,False,False)
    var last = PixelMarquee(MAX_SIDE-64,MAX_SIDE-64,MAX_SIDE,MAX_SIDE,False,False)
    var pair = first.combined(last,modes.ADD)
    assert pair.uniform(0,0,64,64) == 255 and pair.uniform(64,64,128,128) == 0
    assert pair.uniform(MAX_SIDE-64,MAX_SIDE-64,MAX_SIDE,MAX_SIDE) == 255
    var empty = first.combined(last,modes.INTERSECT)
    assert empty.active() and empty.uniform(0,0,64,64) == 0
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,2*TILE_BYTES)
    var brush = PixelBrush.start(1,0xFFFFFFFF)
    plane.begin(selection=pair)
    brush.draw(plane,MAX_SIDE-0.5,MAX_SIDE-0.5)
    assert plane.commit() and plane.tile_count() == 1
    assert plane.sample(MAX_SIDE-1,MAX_SIDE-1) == 0xFFFFFFFF
    assert plane.undo() and plane.redo()
    var refused = False
    try:
        _ = crop_bounds(plane,pair)
    except:
        refused = True
    assert refused
    var full = pair
    for _ in range(2,modes.MAX_SHAPES):
        full = full.combined(first,modes.ADD)
    refused = False
    try:
        full = full.combined(last,modes.SUBTRACT)
    except:
        refused = True
    assert refused and full.count() == modes.MAX_SHAPES
    assert full.combined(first,modes.REPLACE) == first
    assert PixelMarquee.all().combined(first,modes.INTERSECT) == first
    print("Compound masks, tile classification, translation, sparse brush and limits passed")
