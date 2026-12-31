"""Direct color adjustments round before applying fractional selection coverage."""
from moxi.pixel_adjustment import PixelAdjustment, minimum, maximum
from moxi.pixel_color import GRAYSCALE, HUE, SATURATION, THRESHOLD, apply
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def check(kind: Int, amount: Int, expected: UInt32) raises:
    comptime red = UInt32(0xFF000080)
    assert apply(kind,amount,red) == expected
    assert apply(kind,amount,0x87A14200) == 0x87A14200
    var plane = PixelPlane(2,1,4*TILE_BYTES)
    plane.begin()
    plane.put(0,0,red)
    plane.put(1,0,red)
    assert plane.commit()
    plane.begin(selection=PixelMarquee(0,0,1.5,1,False,False),alpha_locked=True)
    var effect = PixelAdjustment(plane,kind,amount)
    assert not len(effect._curve)
    assert effect.advance(plane,1)
    assert plane.sample(0,0) == expected
    var partial = plane.sample(1,0)
    assert partial & 255 == red & 255
    for i in range(1,4):
        var shift = UInt32(8*i)
        var old = (red >> shift) & 255
        var after = (expected >> shift) & 255
        assert ((partial >> shift) & 255) == (127*old+128*after+127)//255
    plane.cancel()
    assert plane.sample(0,0) == red and plane.sample(1,0) == red


def main() raises:
    assert minimum(HUE) == -180 and maximum(HUE) == 180
    assert minimum(SATURATION) == -100 and maximum(SATURATION) == 100
    assert minimum(GRAYSCALE) == 0 and maximum(GRAYSCALE) == 100
    assert minimum(THRESHOLD) == 0 and maximum(THRESHOLD) == 255
    check(GRAYSCALE,37,0xB5141480)
    # Red rounds to 146 before half coverage, yielding 200 instead of 201.
    check(GRAYSCALE,54,0x921D1D80)
    check(GRAYSCALE,100,0x36363680)
    check(HUE,-120,0x0000FF80)
    check(HUE,120,0x00FF0080)
    check(SATURATION,-100,0x80808080)
    check(THRESHOLD,54,0xFFFFFF80)
    check(THRESHOLD,55,0x00000080)
    assert apply(THRESHOLD,0,0x00000001) == 0xFFFFFF01
    assert apply(THRESHOLD,255,0xFFFFFFFF) == 0xFFFFFFFF
    assert apply(SATURATION,100,0x747474CC) == 0x747474CC
    print("Passed HSL, gray, inclusive luma cutoff, selection rounding, hidden RGB and alpha")
