"""Compare compound tile decisions with individual pixel masks and sparse paint."""
import moxi.pixel_marquee as modes
from moxi.pixel_lasso import MASK_SPAN, MaskRow, PixelVertex
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_preview import MaskPreview, MAX_PREVIEW_SIDE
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


def preview() raises:
    var region = PixelMarquee(18,5.25,377.25,156.5,True,False,4)
    region = region.combined(PixelMarquee(86,11,189,135,False,False),modes.SUBTRACT)
    var image = MaskPreview()
    image.prepare(region,0,0,MAX_SIDE,MAX_SIDE)
    assert image.width == MAX_PREVIEW_SIDE and image.height == MAX_PREVIEW_SIDE
    assert image.pixels.capacity() <= 1024*1024
    assert not image.advance(1)
    # Changing the view or the mask invalidates even the first block.
    image.prepare(region,19,4,694,161)
    assert not image.advance(2)
    region.inverted = True
    image.prepare(region,19,4,694,161)
    var blocks = ((image.width+7)//8)*((image.height+7)//8)
    assert not image.advance(blocks-1)
    image.prepare(region,19,4,694,161)
    assert image.advance(1)
    for j in range(image.height):
        for i in range(image.width):
            var x = 19+Int((Float64(i)+0.5)*675/Float64(image.width))
            var weight = Int(region.coverage(x,j+4))
            var index = 4*(j*image.width+i)
            assert image.pixels[index] == 255
            assert Int(image.pixels[index+3]) == ((255-weight)*128+127)//255
    image.prepare(region,0,0,1,1)
    assert image.advance(1) and len(image.pixels) == 4
    image.prepare(PixelMarquee.all(),0,0,1,1)
    assert image.ready() and len(image.pixels) == 0


def rows() raises:
    var free = PixelMarquee.polygon([PixelVertex(4.25,0.25), PixelVertex(137.75,135),
                                     PixelVertex(153.5,16.75), PixelVertex(-28,128)])
    var oval = PixelMarquee(7.75,-11,172,98.5,True,False)
    var cut = free.combined(oval,modes.SUBTRACT)
    cut.inverted = True
    var both = cut.combined(free.local(-50,-4),modes.INTERSECT).local(7,-13)
    var values = MaskRow(0)
    # The edge crosses the pixel at heights averaging 21/34.
    # Its area times 255 is exactly 157.5.
    var half = PixelMarquee.polygon([PixelVertex(10.25,11.125),PixelVertex(1.75,5.375),
                                     PixelVertex(-0.625,2.375),PixelVertex(12.5,4.25)])
    assert half.row(-4,10,18,values) == -1
    assert half.coverage(9,10) == 158 and values[13] == 158
    for original in [PixelMarquee.all(),free,oval,cut,both]:
        for radius in [0,1,16,64]:
            for flip in [False,True]:
                var mask = original
                mask.feather = radius
                mask.inverted = flip
                for y in range(-68,200,7):
                    for x in range(-71,235,38):
                        for n in [1,19,MASK_SPAN]:
                            var level = mask.row(x,y,n,values)
                            for j in range(n):
                                var actual = level if level >= 0 else Int(values[j])
                                assert actual == Int(mask.coverage(x+j,y))
    for n in [-1,0,MASK_SPAN+1]:
        var failed = False
        try:
            _ = free.row(0,0,n,values)
        except:
            failed = True
        assert failed


def lasso() raises:
    # Triangle, clockwise and counterclockwise. Diagonal pixels get
    # half coverage even across tile boundaries or shifted origins.
    var a = PixelVertex(0,0)
    var b = PixelVertex(128,0)
    var c = PixelVertex(0,128)
    var d = PixelVertex(128,128)
    var tri = PixelMarquee.polygon([a,b,c])
    var other = PixelMarquee.polygon([c,b,a])
    assert tri.uniform(0,0,64,64) == 255 and tri.uniform(64,64,128,128) == 0
    assert tri.uniform(0,64,64,128) == -1
    assert tri == PixelMarquee.polygon([a,b,c])
    var local = tri.local(5,-4)
    assert local.lasso.point(0) == PixelVertex(-5,4)
    var frame = PixelMarquee(0,0,128,128,False,False)
    var cut = frame.combined(tri,modes.SUBTRACT).local(-7,12)
    assert cut.part(1).lasso.point(1) == PixelVertex(135,-12)
    for y in range(128):
        for x in range(128):
            var expected = 255 if x+y < 127 else 128 if x+y == 127 else 0
            assert Int(tri.coverage(x,y)) == expected
            assert Int(other.coverage(x,y)) == expected
            assert Int(local.coverage(x-5,y+4)) == expected
            assert Int(cut.coverage(x+7,y-12)) == 255-expected
    tri.feather = 8
    assert tri.coverage(63,64) == 128 and tri.coverage(64,64) < 128
    assert tri.uniform(0,0,64,64) == -1 and tri.uniform(8,8,55,55) == 255
    var crossed = PixelMarquee.polygon([a,d,b,c])
    assert crossed.coverage(32,64) == 255 and crossed.coverage(96,64) == 255
    assert crossed.coverage(64,32) == 0 and crossed.coverage(63,63) == 128
    var notch = PixelMarquee.polygon([a,b,d,PixelVertex(64,128),PixelVertex(64,64),PixelVertex(0,64)])
    assert notch.uniform(0,0,128,64) == 255 and notch.uniform(0,64,64,128) == 0
    assert notch.uniform(64,0,128,128) == 255
    var failed = False
    try:
        _ = PixelMarquee.polygon([a,b,a])
    except:
        failed = True
    assert failed
    var prefix = List[PixelVertex]()
    for x in range(512):
        prefix.append(PixelVertex(Float64(x),0))
    for x in range(512):
        prefix.append(PixelVertex(511-Float64(x),100))
    var long_shape = PixelMarquee.polygon(prefix)
    var repeated = long_shape
    for _ in range(3):
        repeated = repeated.combined(long_shape,modes.ADD)
    failed = False
    try:
        repeated = repeated.combined(other,modes.SUBTRACT)
    except:
        failed = True
    assert failed and repeated.count() == 4
    prefix.append(a)
    failed = False
    try:
        _ = PixelMarquee.polygon(prefix)
    except:
        failed = True
    assert failed
    var huge = PixelMarquee.polygon([a,PixelVertex(MAX_SIDE,0),PixelVertex(0,MAX_SIDE)])
    assert huge.uniform(0,0,4096,4096) == 255
    assert huge.uniform(MAX_SIDE-64,MAX_SIDE-64,MAX_SIDE,MAX_SIDE) == 0
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,4*TILE_BYTES)
    var brush = PixelBrush.start(32,0xFFFFFFFF,pencil=True)
    plane.begin(selection=huge)
    brush.draw(plane,MAX_SIDE-32,32)
    assert plane.commit() and plane.tile_count() == 1
    assert plane.sample(MAX_SIDE-33,32) == 0xFFFFFF80
    assert plane.sample(MAX_SIDE-32,32) == 0


def main() raises:
    rows()
    lasso()
    preview()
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
