"""Auto white balance uses the original, weighted channel distributions."""
from moxi.pixel_adjustment import PixelAdjustment, LEVELS
from moxi.pixel_histogram import PixelHistogram
from moxi.pixel_levels import PixelLevels, LevelRange, LevelPoint
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import MAX_SIDE, PixelPlane, TILE_BYTES


def endpoints():
    var hist = PixelHistogram()
    var spec = PixelLevels()
    assert not hist.balance(spec)
    hist.start()
    hist.ready = True
    assert not hist.balance(spec)
    for count in [1999,2000,70_000]:
        hist.start()
        hist.count(0x010203FF,255)
        hist.count(0xFFFDFEFF,255)
        for i in range(count-2):
            hist.count(UInt32(0x204080FF if i%2 else 0xC03080FF),255)
        hist.count(0x00000000,255)
        hist.count(0xFFFFFFFF,0)
        spec = PixelLevels()
        spec.rgb = LevelRange(4,240,88)
        spec.green = LevelRange(8,222,157,230,43)
        spec.blue = LevelRange(35,168)
        assert not hist.balance(spec)
        hist.ready = True
        assert hist.balance(spec)
        assert spec.rgb == LevelRange(4,240,88)
        if count < 2000:
            assert spec.red == LevelRange(1,255)
            assert spec.green == LevelRange(2,253,157,230,43)
            assert spec.blue == LevelRange(3,254)
        else:
            assert spec.red == LevelRange(32,192)
            assert spec.green == LevelRange(48,64,157,230,43)
            assert spec.blue == LevelRange(35,168)
        assert not hist.balance(spec)

    # The two dim samples at the low end together weigh 255, exactly
    # 1/2000 of the total. One additional unit at that end moves black.
    for extra in range(2):
        hist.start()
        hist.count(0x0808087F,1)
        hist.count(0x10101001,128+extra)
        for _ in range(1999):
            hist.count(0x40404001,255)
        hist.ready = True
        spec = PixelLevels()
        assert hist.balance(spec) == Bool(extra)
        if extra:
            assert spec.red == LevelRange(16,64)


def eyedroppers() raises:
    var spec = PixelLevels()
    spec.rgb = LevelRange(2,251,120,30,240)
    spec.blue = LevelRange(0,255,173,220,8)
    var base = spec
    assert spec.pick(LevelPoint.BLACK,0x11223301)
    assert spec.pick(LevelPoint.WHITE,0xDDEEFF80)
    assert spec.red == LevelRange(17,221)
    assert spec.green == LevelRange(34,238)
    assert spec.blue == LevelRange(51,255,173,220,8)
    assert spec.rgb == base.rgb
    var original = spec
    for point in [LevelPoint.BLACK,LevelPoint.WHITE,LevelPoint.GRAY,LevelPoint(-1)]:
        assert not spec.pick(point,0x70707000)
    assert not spec.pick(LevelPoint.BLACK,0x2244FFFF)
    assert not spec.pick(LevelPoint.WHITE,0xF04433FF)
    assert not spec.pick(LevelPoint.GRAY,0x8050FFFF)
    assert not spec.pick(LevelPoint.GRAY,0x8050FEFF)
    assert not spec.pick(LevelPoint(3),0x304050FF)
    assert spec == original
    assert spec.pick(LevelPoint.GRAY,0x4488CCFF)
    assert spec.rgb == base.rgb
    assert spec.blue.low == 220 and spec.blue.high == 8
    assert abs(spec.red.map(68)-128) < 1
    assert abs(spec.green.map(136)-128) < 1
    assert abs(spec.blue.map(204)-114) < 2
    assert spec.red.gamma > spec.green.gamma > spec.blue.gamma
    for i in range(256):
        var levels = PixelLevels()
        var color = UInt32(i)*UInt32(0x01010100) | 255
        if levels.pick(LevelPoint.GRAY,color):
            assert 1 <= i <= 238 and levels.red == levels.green == levels.blue
            assert abs(levels.red.map(Float64(i))-128) <= 5
            assert levels.pick(LevelPoint.GRAY,color)
        else:
            assert i == 0 or i >= 239
            assert levels == PixelLevels()
    print("Passed black, white and gray points, all-or-none picks and 256 gray inputs")


def main() raises:
    eyedroppers()
    endpoints()
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,12*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x204080FF)
    plane.put(1,0,0x01020300)
    plane.put(64,0,0xC0204080)
    plane.put(MAX_SIDE-1,MAX_SIDE-1,0xFFFFFFFF)
    assert plane.commit()
    var box = PixelMarquee(0.5,0,65,1,False,False)
    plane.begin(alpha_locked=True,selection=box)
    var edit = PixelAdjustment(plane,LEVELS,0)
    var spec = PixelLevels()
    assert not edit.advance(plane,1)
    assert not edit.histogram.balance(spec)
    assert edit.advance(plane,2) and not plane.pending_count()
    assert edit.histogram.balance(spec)
    assert spec.red == LevelRange(32,192)
    assert spec.green == LevelRange(32,64)
    assert spec.blue == LevelRange(64,128)
    plane.cancel()
    plane.begin(alpha_locked=True,selection=box)
    edit.remap(plane,spec)
    assert edit.advance(plane,3)
    assert plane.sample(0,0) == 0x10A0C0FF
    assert plane.sample(1,0) == 0x01020300
    assert plane.sample(64,0) == 0xFF000080
    assert plane.sample(MAX_SIDE-1,MAX_SIDE-1) == 0xFFFFFFFF
    assert plane.commit() and plane.undo() and plane.sample(0,0) == 0x204080FF
    assert plane.redo() and plane.sample(64,0) == 0xFF000080
    print("Auto white balance passed exact cutoffs, weighted tails, flat channels, sparse selections and undo")
