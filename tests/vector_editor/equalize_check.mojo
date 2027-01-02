"""Compare histogram equalization to direct weighted ranks and exercise replay."""
from moxi.pixel_adjustment import PixelAdjustment, EQUALIZE, RGB_LOOKUP
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES
from moxi.pixel_histogram import PixelHistogram, OPAQUE
from moxi.pixel_marquee import PixelMarquee


def rank_test() raises:
    var plane = PixelPlane(259,1,32*TILE_BYTES)
    var samples = List[UInt32]()
    plane.begin()
    for x in range(259):
        var value = (UInt32((x*53)%256) << 24 | UInt32((x*21)%193) << 16
                     | UInt32(x%11) << 8 | UInt32((x*157)%256))
        samples.append(value)
        plane.put(x,0,value)
    assert plane.commit()
    var selection = PixelMarquee(1.5,0,257.75,1,False,False)
    plane.begin(selection=selection,alpha_locked=True)
    var op = PixelAdjustment(plane,EQUALIZE,100)
    assert not op.advance(plane,0)
    assert not op.advance(plane,3) and not op.histogram.ready
    assert not plane.pending_count() and not len(op.finished_lookup(plane))
    plane.cancel()
    plane.begin(selection=selection,alpha_locked=True)
    op.equalize_strength(73)
    assert not op.advance(plane,5) and op.histogram.ready
    assert not plane.pending_count() and not len(op.finished_lookup(plane))
    assert not op.advance(plane,1) and plane.pending_count() == 1
    plane.cancel()
    plane.begin(selection=selection,alpha_locked=True)
    op.equalize_strength(0)
    assert op.advance(plane,0) and not plane.pending_count()
    op.equalize_strength(37)
    assert op.advance(plane,5) and not len(op.finished_lookup(plane))
    for i in range(len(samples)):
        var old = samples[i]
        var coverage = Int(selection.coverage(i,0))
        if not coverage or not (old & 255):
            assert plane.sample(i,0) == old
            continue
        var expected = old & 255
        for shift in [8,16,24]:
            var input = Int((old >> UInt32(shift)) & 255)
            var total = 0
            var rank = 0
            for j in range(len(samples)):
                var weight = Int(samples[j] & 255)*Int(selection.coverage(j,0))
                total += weight
                if Int((samples[j] >> UInt32(shift)) & 255) <= input:
                    rank += weight
            var target = (rank*255+total//2)//total
            var toned = (target*37+input*63+50)//100
            var mixed = (toned*coverage+input*(255-coverage)+127)//255
            expected |= UInt32(mixed) << UInt32(shift)
        assert plane.sample(i,0) == expected
    assert plane.commit() and plane.undo()
    for i in range(len(samples)):
        assert plane.sample(i,0) == samples[i]


def sparse() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,12*TILE_BYTES)
    var last = MAX_SIDE-1
    plane.begin()
    plane.put(0,0,0x0A5040FF)
    plane.put(last,last,0x64404055)
    plane.put(last-1,last,0xFF00FF00)
    assert plane.commit()
    plane.begin(alpha_locked=True)
    var op = PixelAdjustment(plane,EQUALIZE,100)
    assert not op.advance(plane,2) and op.histogram.ready and not plane.pending_count()
    assert not op.advance(plane,1) and not len(op.finished_lookup(plane))
    assert op.advance(plane,1)
    assert plane.sample(0,0) == 0xBFFFFFFF and plane.sample(last,last) == 0xFF40FF55
    assert plane.sample(last-1,last) == 0xFF00FF00
    var lut = op.finished_lookup(plane)
    assert len(lut) == 768
    assert plane.commit() and plane.undo()
    plane.begin()
    var replay = PixelAdjustment(plane,RGB_LOOKUP,0,lookup=lut)
    assert replay.advance(plane,2)
    assert plane.sample(0,0) == 0xBFFFFFFF and plane.sample(last,last) == 0xFF40FF55
    assert plane.sample(last-1,last) == 0xFF00FF00
    assert plane.commit() and plane.undo()
    plane.begin(selection=PixelMarquee(16,16,17,17,False,False))
    var none = PixelAdjustment(plane,EQUALIZE,100)
    assert none.advance(plane,2) and not plane.commit() and plane.can_redo()


def maximum_mass() raises:
    var h = PixelHistogram()
    h.start()
    var total = UInt64(MAX_SIDE)*UInt64(MAX_SIDE)*UInt64(OPAQUE)
    for c in range(3):
        h._bins[c*256+1] = total//2
        h._bins[c*256+255] = total//2
    h.ready = True
    var lut = List[Int]()
    h.equalize(100,lut)
    assert len(lut) == 768
    for i in range(768):
        assert lut[i] == (0 if i%256 == 0 else 255 if i%256 == 255 else 128)


def main() raises:
    rank_test()
    sparse()
    maximum_mass()
    print("Passed weighted Equalize, preview restart, sparse undo, lookup replay and maximum mass")
