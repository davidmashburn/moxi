"""Freeze a completed RGB preview and compare replay byte for byte."""
from moxi import pixel_adjustment as a
from moxi.pixel_curves import PixelCurves
from moxi.pixel_levels import PixelLevels, LevelRange
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_temperature import PixelTemperature
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def reject(plane: PixelPlane, count: Int, kind: Int = a.RGB_LOOKUP, amount: Int = 0) raises:
    var failed = False
    try:
        _ = a.PixelAdjustment(plane,kind,amount,lookup=List[UInt8](length=count,fill=0))
    except:
        failed = True
    assert failed


def check(mut plane: PixelPlane, var preview: a.PixelAdjustment, size: Int) raises:
    plane.begin(alpha_locked=True)
    assert not preview.advance(plane,1)
    assert not len(preview.finished_lookup(plane))
    assert preview.advance(plane,16)
    var table = preview.finished_lookup(plane)
    assert len(table) == size
    var expected = List[UInt32]()
    for y in range(plane.height):
        for x in range(plane.width):
            expected.append(plane.sample(x,y))
    plane.cancel()
    assert not len(preview.finished_lookup(plane))
    plane.begin(alpha_locked=True)
    var replay = a.PixelAdjustment(plane,a.RGB_LOOKUP,0,lookup=table)
    while not replay.advance(plane,1):
        pass
    assert replay.finished_lookup(plane) == table
    for y in range(plane.height):
        for x in range(plane.width):
            var sample = plane.sample(x,y)
            assert sample == expected[y*plane.width+x]
            var before = plane.sample(x,y,False)
            assert (sample & 255) == (before & 255)
            if not (before & 255):
                assert sample == before
    plane.cancel()


def main() raises:
    var plane = PixelPlane(257,3,10*TILE_BYTES)
    plane.begin()
    for x in range(plane.width):
        var rgb = UInt32(((x & 255)<<24) | (((x*3) & 255)<<16) | (((x*7) & 255)<<8))
        plane.put(x,0,rgb | 255)
        plane.put(x,1,rgb | 78)
        plane.put(x,2,rgb)
    plane.install_initial()
    for n in [0,1,255,257,512,767,769]:
        reject(plane,n)
    reject(plane,256,a.BRIGHTNESS)
    reject(plane,256,a.RGB_LOOKUP,1)
    for kind in [a.BRIGHTNESS,a.CONTRAST,a.NEGATIVE,a.EXPOSURE]:
        var edit = a.PixelAdjustment(plane,kind,37,black=-17 if kind == a.EXPOSURE else 0)
        check(plane,edit^,256)
    var temperature = a.PixelAdjustment(plane,a.TEMPERATURE,0,temperature=PixelTemperature(3300,6400))
    check(plane,temperature^,768)
    var levels = PixelLevels()
    levels.blue = LevelRange(15,231,75)
    levels.red = LevelRange(23,239,95,255,66)
    var leveled = a.PixelAdjustment(plane,a.LEVELS,0,levels=levels)
    check(plane,leveled^,768)
    var curves = PixelCurves()
    _ = curves.green.add(173,21)
    _ = curves.rgb.add(128,156)
    var curved = a.PixelAdjustment(plane,a.CURVES,0,curves=curves)
    check(plane,curved^,768)
    plane.begin(selection=PixelMarquee(0,0,120.5,2,False,False))
    var selected = a.PixelAdjustment(plane,a.BRIGHTNESS,50)
    assert selected.advance(plane,16)
    assert not len(selected.finished_lookup(plane))
    plane.cancel()
    for kind in [a.HUE,a.THRESHOLD,a.CLEAR,a.COLOR_TO_ALPHA,a.SHARPEN]:
        plane.begin()
        var other = a.PixelAdjustment(plane,kind,a.default_amount(kind))
        assert other.advance(plane,16)
        assert not len(other.finished_lookup(plane))
        plane.cancel()
    print("RGB transfer tables matched seven previews including locked alpha and invisible RGB")
