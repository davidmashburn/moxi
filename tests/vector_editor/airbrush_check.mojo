"""Portable spray timing, pressure and one edit across all reflected tips."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi_vector.airbrush import Airbrush, SprayClock, MOTION_ONLY
from moxi_vector.pixel_symmetry import OpacityPressure, PixelSymmetry
from moxi_vector.symmetry import Mirror


def schedule():
    var clock = SprayClock()
    _ = clock.advance(100_000_000,MOTION_ONLY)
    var one,at,step = clock.advance(100_000_000,10)
    assert one == 1 and at == 1 and step == 1
    clock.start(15)
    var total = 0
    for i in range(1,101):
        var n,first,stride = clock.advance(15+UInt64(i)*10_000_000,59)
        assert n == 0 or (n == 1 and first >= 0 and first <= 1 and stride >= 1)
        total += n
    assert total == 59
    var count,a,b = clock.advance(10,59)
    assert count == 0 and a == 0 and b == 0
    count,a,b = clock.advance(1_010_000_015,59)
    assert not count and not a and not b
    count,a,b = clock.advance(~UInt64(0),60)
    assert count == 4 and a > 0.99 and b > 0


def stationary() raises:
    var plane = PixelPlane(66,10,4*TILE_BYTES)
    var brush = PixelBrush.start(1,255,pencil=True)
    var tips = PixelSymmetry(brush,Mirror.X,33,0,air=Airbrush(32,10))
    plane.begin()
    assert not tips.needs_frames()
    tips.draw(plane,1,1,now=123)
    assert tips.needs_frames()
    tips.hold(plane,100_000_122)
    assert plane.sample(1,1) == 32 and plane.sample(64,1) == 32
    tips.hold(plane,100_000_123)
    assert plane.sample(1,1) == 60 and plane.sample(64,1) == 60
    tips.hold(plane,100)
    tips.draw(plane,1,1,now=100_000_123)
    assert plane.sample(1,1) == 60
    tips.draw(plane,1,1,end=True,now=200_000_123)
    assert not tips.needs_frames()
    tips.hold(plane,300_000_123)
    assert plane.sample(1,1) == 84
    assert plane.commit() and plane.undo() and not plane.sample(64,1)
    assert plane.redo() and plane.sample(64,1) == 84
    plane.begin()
    tips = PixelSymmetry(brush,Mirror.OFF,0,0,air=Airbrush(32,MOTION_ONLY))
    tips.draw(plane,2,2)
    tips.hold(plane,1_000_000_000)
    tips.draw(plane,4,2,now=1_000_000_000)
    assert not tips.needs_frames()
    for x in range(2,5):
        assert plane.sample(x,2) == 32
    plane.cancel()


def frames() raises:
    var brush = PixelBrush.start(1,255,pencil=True)
    var plane = PixelPlane(32,2,TILE_BYTES*3)
    for frame in [0,75,100,125]:
        var tips = PixelSymmetry(brush,Mirror.OFF,0,0,spacing=200,air=Airbrush(32,10))
        plane.begin()
        tips.draw(plane,0.5,0.5)
        tips.hold(plane,UInt64(frame)*1_000_000)
        tips.draw(plane,20.5,0.5,now=200_000_000)
        # At 100 ms a stationary frame has already emitted the first
        # tick at the last reported position. Earlier redraws are inert.
        assert plane.sample(0,0) == UInt32(60 if frame >= 100 else 32)
        assert plane.sample(10,0) == UInt32(32 if frame >= 100 else 60)
        assert plane.sample(20,0) == 60
        plane.cancel()


def ramp(split: Bool, minimum: Int) raises -> PixelPlane:
    var plane = PixelPlane(80,32,8*TILE_BYTES)
    var brush = PixelBrush.start(16,0x8899AAFF,hardness=34)
    var tips = PixelSymmetry(brush,Mirror.OFF,0,0,air=Airbrush(43,20),opacity=OpacityPressure(minimum))
    plane.begin()
    tips.draw(plane,8,16,0.25)
    if split:
        for j in [1,3,6,7]:
            var t = Float64(j)/8
            tips.draw(plane,8+48*t,16,0.25+0.75*t,now=UInt64(j)*25_000_000)
    tips.draw(plane,56,16,1,True,200_000_000)
    assert plane.commit()
    return plane^


def limits() raises:
    var brush = PixelBrush.start(3,255,pencil=True)
    for config in [Airbrush(256),Airbrush(-1),Airbrush(10,61),Airbrush(10,-1)]:
        var failed = False
        try:
            _ = PixelSymmetry(brush,Mirror.OFF,0,0,air=config)
        except:
            failed = True
        assert failed
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,8*TILE_BYTES)
    plane.begin()
    var tips = PixelSymmetry(brush,Mirror.OFF,0,0,air=Airbrush(32))
    tips.draw(plane,8,8)
    tips.hold(plane,5_000_000_000)
    assert plane.sample(8,8) == 124
    var cancelled = False
    try:
        tips.draw(plane,-20000,8,now=6_000_000_000)
    except:
        cancelled = True
    assert cancelled and not plane.sample(8,8) and not plane.payload_bytes()


def main() raises:
    schedule()
    frames()
    stationary()
    for minimum in [100,37,0]:
        var a = ramp(True,minimum)
        var b = ramp(False,minimum)
        for y in range(32):
            for x in range(80):
                assert a.sample(x,y) == b.sample(x,y), String(minimum,"%, ",x,",",y)
    limits()
    print("Airbrush cadence, held and motion-only marks, pressure, symmetry, history and limits passed")
