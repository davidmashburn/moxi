"""Check disk selection filters against independent per-pixel neighborhoods."""
from moxi.pixel_channel import LIMIT, PixelChannel
from moxi.pixel_lasso import MaskRow
from moxi.pixel_marquee import PixelMarquee, SUBTRACT
from moxi.pixel_morphology import SelectionFilter, GROW, SHRINK, BORDER, MAX_RADIUS


def reference(pixels: List[UInt8], w: Int, h: Int, x: Int, y: Int,
              radius: Int, mode: Int, extend: Bool) -> Int:
    var lo = 255
    var hi = 0
    for dy in range(-radius,radius+1):
        for dx in range(-radius,radius+1):
            if dx*dx+dy*dy > radius*radius:
                continue
            var u = x+dx
            var v = y+dy
            if 0 <= u < w and 0 <= v < h:
                var a = Int(pixels[v*w+u])
                lo = min(lo,a)
                hi = max(hi,a)
            elif not extend:
                lo = 0
    return hi if mode == GROW else lo if mode == SHRINK else hi-lo


def compare(source: PixelMarquee, w: Int, h: Int, radius: Int, step: Int) raises:
    var pixels = List[UInt8]()
    for y in range(h):
        for x in range(w):
            pixels.append(source.coverage(x,y))
    for extend in [False,True]:
        for mode in [GROW,SHRINK,BORDER]:
            var job = SelectionFilter(source,w,h,mode,radius,extend)
            assert not job.advance(0)
            var calls = 0
            while not job.advance(step):
                calls += 1
                assert calls < 4096
            assert job.ready() and job.advance(0)
            var result = job^.finish()
            assert result.active() and result.feather == 0 and result.count() == 1
            assert result.coverage(-1,0) == 0 and result.coverage(w,h-1) == 0
            for y in range(h):
                for x in range(0,w,64):
                    var row = MaskRow(0)
                    var n = min(w-x,64)
                    var level = result.row(x,y,n,row)
                    for i in range(n):
                        var expected = reference(pixels,w,h,x+i,y,radius,mode,extend)
                        assert (level if level >= 0 else Int(row[i])) == expected
                        assert Int(result.coverage(i+x,y)) == expected


def mixed() raises:
    var data = PixelChannel(145,79,False)
    var pixels = List[UInt32](length=64,fill=0)
    for y in range(79):
        for x in range(0,145,64):
            for i in range(64):
                pixels[i] = UInt32((17*(x+i)+y*11)%256)
            data.add_alpha(x,y,pixels)
    var a = PixelMarquee.from_channel(data^,-9,-6,3)
    var b = PixelMarquee(35.5,12,85.25,84,True,False)
    var source = a.combined(b,SUBTRACT)
    compare(source,131,67,1,1)
    source.inverted = True
    compare(source,131,67,5,7)
    compare(a,19,11,MAX_RADIUS,511)
    compare(a,1,1,3,1)
    compare(PixelMarquee(0,0,137,65,False,False),137,65,3,31)
    compare(PixelMarquee(5.25,3.5,29.75,17.1,False,False),71,65,9,3)


def sparse() raises:
    var corner = PixelMarquee(LIMIT-1,LIMIT-1,LIMIT,LIMIT,False,False)
    var grow = SelectionFilter(corner,LIMIT,LIMIT,GROW,5)
    assert grow.advance(300)
    var disk = grow^.finish()
    assert disk.channel_tiles() == 1
    assert disk.coverage(LIMIT-4,LIMIT-5) == 255 and disk.coverage(LIMIT-5,LIMIT-5) == 0
    var full = PixelMarquee(0,0,LIMIT,LIMIT,False,False)
    var shrink = SelectionFilter(full,LIMIT,LIMIT,SHRINK,MAX_RADIUS,True)
    assert shrink.advance(65)
    var page = shrink^.finish()
    assert page.channel_tiles() == 0 and page.coverage(0,0) == 255 and page.coverage(-1,0) == 0
    # A small soft hole in an otherwise full million-square selection.
    var hole = PixelMarquee(130.25,136.75,161.5,166.25,False,True)
    var soft = SelectionFilter(hole,LIMIT,LIMIT,SHRINK,3,True)
    assert soft.advance(1500)
    var negative = soft^.finish()
    assert negative.channel_tiles() <= 4 and negative.coverage(0,0) == 255
    assert negative.coverage(127,144) == 64 and negative.coverage(128,144) == 0
    assert negative.coverage(LIMIT-1,LIMIT-1) == 255 and negative.coverage(LIMIT,17) == 0
    for r in [0,1,8,64]:
        negative.feather = r
        for y in [0,144,211]:
            var row = MaskRow(0)
            var level = negative.row(114,y,64,row)
            for i in range(64):
                var a = level if level >= 0 else Int(row[i])
                assert a == Int(negative.coverage(114+i,y))


def rejection() raises:
    var box = PixelMarquee(0,0,LIMIT//2,LIMIT,False,False)
    var huge = SelectionFilter(box,LIMIT,LIMIT,GROW,1)
    var rejected = False
    try:
        _ = huge.advance(2000)
    except:
        rejected = True
    assert rejected and not huge.ready() and box.coverage(10,10) == 255
    rejected = False
    try:
        _ = huge^.finish()
    except:
        rejected = True
    assert rejected
    for i in range(5):
        rejected = False
        try:
            _ = SelectionFilter(PixelMarquee.all() if i == 0 else box,
                                0 if i == 1 else 64,64,BORDER+1 if i == 2 else GROW,
                                0 if i == 3 else MAX_RADIUS+1 if i == 4 else 1)
        except:
            rejected = True
        assert rejected
    var cancelled = SelectionFilter(box,77,77,SHRINK,4)
    assert not cancelled.advance(17)
    rejected = False
    try:
        _ = cancelled^.finish()
    except:
        rejected = True
    assert rejected and box.coverage(0,0) == 255


def main() raises:
    mixed()
    sparse()
    rejection()
    print("Round grow, shrink, smooth border, page edges, sparse masks and cancellation passed")
