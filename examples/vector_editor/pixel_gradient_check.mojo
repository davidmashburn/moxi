"""Pixel gradient sampling, sparse traversal and transactional painting."""
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi.pixel_channel import PixelChannel
from moxi.pixel_marquee import PixelMarquee, SUBTRACT, ADD
from moxi.pixel_gradient import GradientRamp, PixelGradient, EXTEND, REPEAT, REFLECT


def sampling() raises:
    var first = UInt32(0xFF800000)
    var last = UInt32(0x0080FFFF)
    var linear = GradientRamp(1.5,2.5,5.5,2.5,first,last)
    assert linear.sample(0,1) == first
    assert linear.sample(3,99) == 0x80808080
    assert linear.sample(7,4) == last
    var circle = GradientRamp(0.5,0.5,6.5,8.5,first,last,True)
    assert circle.sample(3,4) == linear.sample(3,2)
    assert circle.sample(10,0) == last
    assert circle.sample(0,-11) == last
    var saw = GradientRamp(1.5,0.5,5.5,0.5,first,last,False,REPEAT)
    var mirror = GradientRamp(1.5,0.5,5.5,0.5,first,last,False,REFLECT)
    assert saw.sample(5,0) == first and mirror.sample(5,0) == last
    assert saw.sample(0,0) == linear.sample(4,2)
    assert mirror.sample(0,0) == linear.sample(2,2)
    assert saw.sample(6,0) == linear.sample(2,2)
    assert mirror.sample(6,0) == linear.sample(4,2)
    for spread in [-1,EXTEND,REFLECT+1]:
        var failed = False
        try:
            _ = GradientRamp(0,0,Float64(spread),0,first,last,False,spread)
        except:
            failed = True
        assert failed


def compare(locked: Bool, radial: Bool, spread: Int) raises:
    var a = PixelPlane(133,71,16*TILE_BYTES)
    var b = PixelPlane(133,71,16*TILE_BYTES)
    a.begin()
    b.begin()
    for y in range(a.height):
        for x in range(a.width):
            var old = UInt32(0x80664400) | UInt32((x*y)%256)
            a.put(x,y,old)
            b.put(x,y,old)
    assert a.commit() and b.commit()
    var mask = PixelMarquee(2.75,7.25,128.5,69.5,True,False,11)
    var cut = PixelMarquee(55.75,62.5,82,79,False,False)
    mask = mask.combined(cut,SUBTRACT)
    mask.inverted = radial
    a.begin(alpha_locked=locked,selection=mask)
    b.begin(alpha_locked=locked,selection=mask)
    var ramp = GradientRamp(17.25,37,62.5,73.5,0xCC3344D9,0x1768FF00,radial,spread)
    var job = PixelGradient(a,ramp)
    while not job.advance(a,1):
        pass
    for y in range(a.height):
        for x in range(a.width):
            b.paint(x,y,ramp.sample(x,y))
            assert a.sample(x,y) == b.sample(x,y)
            assert a.sample(x,y,False) == b.sample(x,y,False)
    assert a.commit() and a.undo()
    assert a.sample(64,63) == b.sample(64,63,False)
    assert a.redo() and a.sample(64,63) == b.sample(64,63)


def sparse() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,12*TILE_BYTES)
    var end = MAX_SIDE-1
    var last = Float64(end)+0.5
    var data = PixelChannel(MAX_SIDE,MAX_SIDE,False)
    data.add(MAX_SIDE-64,end,UInt64(1)<<63)
    var mask = PixelMarquee.from_channel(data^,0,0)
    var first = PixelMarquee(0,0,1,1,False,False)
    var ramp = GradientRamp(0.5,0.5,last,last,0x112233FF,0x556677FF)
    plane.begin(selection=mask.combined(first,ADD))
    var job = PixelGradient(plane,ramp)
    assert job.advance(plane,128)
    assert plane.pending_count() == 2
    assert plane.sample(0,0) == ramp.first and plane.sample(end,end) == ramp.last
    assert not plane.sample(end,end-1) and not plane.sample(0,1)
    assert plane.commit()
    plane.begin(alpha_locked=True)
    job = PixelGradient(plane,GradientRamp(0,0,1,1,0xAABBCCFF,0xAABBCCFF))
    assert job.advance(plane,2) and plane.pending_count() == 2
    assert plane.sample(0,0) == 0xAABBCCFF and not plane.sample(end,end-1)
    plane.cancel()
    assert plane.sample(0,0) == ramp.first
    plane.begin()
    job = PixelGradient(plane,GradientRamp(last,last,last-5,last,0x0000FFFF,0x0000FF00,True))
    assert job.advance(plane,64) and plane.pending_count() == 1
    assert plane.sample(end,end) == 0x0000FFFF and plane.sample(end-5,end) == 0
    plane.cancel()
    plane.begin(TILE_BYTES)
    job = PixelGradient(plane,ramp)
    var failed = False
    try:
        _ = job.advance(plane,64)
    except:
        failed = True
    assert failed and not plane.pending_count() and plane.can_undo()
    assert plane.sample(0,0) == ramp.first and plane.sample(end,end) == ramp.last
    assert plane.payload_bytes() == 2*TILE_BYTES


def main() raises:
    sampling()
    for locked in [False,True]:
        for radial in [False,True]:
            for spread in [EXTEND,REPEAT,REFLECT]:
                compare(locked,radial,spread)
    sparse()
    print("Gradient stops, repeats, locks, compound feather, sparse culling, rollback and undo passed")
