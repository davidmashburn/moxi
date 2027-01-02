"""Freeze a completed RGB preview and compare replay byte for byte."""
from moxi import pixel_adjustment as a
from moxi.pixel_curves import PixelCurves
from moxi.pixel_histogram import PixelHistogram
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


def compare_rows(mut plane: PixelPlane, var edit: a.PixelAdjustment) raises:
    # A full-coverage marquee takes the independent selection-aware row
    # path. Compare every pixel including the short final tile.
    plane.begin(alpha_locked=True)
    while not edit.advance(plane,2):
        pass
    var bytes = edit.finished_lookup(plane)
    var expected = List[UInt32]()
    for y in range(plane.height):
        for x in range(plane.width):
            expected.append(plane.sample(x,y))
    plane.cancel()
    var full = PixelMarquee(0,0,Float64(plane.width),Float64(plane.height),False,False)
    plane.begin(alpha_locked=True,selection=full)
    var rows = a.PixelAdjustment(plane,a.RGB_LOOKUP,0,lookup=bytes)
    while not rows.advance(plane,1):
        pass
    assert not len(rows.finished_lookup(plane))
    for y in range(plane.height):
        for x in range(plane.width):
            assert expected[y*plane.width+x] == plane.sample(x,y)
    plane.cancel()


def no_room() raises:
    var plane = PixelPlane(128,64,2*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x01234500)
    plane.put(127,63,0xFFFFFFFF)
    plane.install_initial()
    plane.begin(alpha_locked=True)
    var brighter = a.PixelAdjustment(plane,a.BRIGHTNESS,25)
    assert brighter.advance(plane,2) and not plane.pending_count()
    assert not plane.commit() and plane.payload_bytes() == 2*TILE_BYTES
    assert plane.sample(0,0) == 0x01234500 and plane.sample(127,63) == 0xFFFFFFFF


def histogram_paths() raises:
    # Refuse invalid byte spans before touching the packed storage.
    var hist = PixelHistogram()
    var raw = List[UInt8](length=8,fill=1)
    for i in range(5):
        if i == 1:
            hist.start()
        var failed = False
        try:
            hist.count_rgba(raw,-1 if i == 1 else 9 if i == 2 else 0,
                            -1 if i == 3 else 3 if i == 4 else 1)
        except:
            failed = True
        assert failed
    hist.count_rgba(raw,8,0)
    hist.count_rgba(raw,4,1)
    hist.ready = True
    assert hist.weight(0,1) == 3*255

    # Last row and column are short. Some pixels have hidden RGB, others
    # contribute a partial weight. Compare every bin and output pixel
    # against the selection-aware path, including the first live preview.
    var plane = PixelPlane(129,67,12*TILE_BYTES)
    plane.begin()
    for y in range(plane.height):
        for x in range(plane.width):
            var k = x+y*plane.width
            plane.put(x,y,UInt32((k*3958177) & 0xFFFFFFFF))
    plane.install_initial()
    var full = PixelMarquee(0,0,Float64(plane.width),Float64(plane.height),False,False)
    var levels = PixelLevels()
    levels.red = LevelRange(39,250,65,10,247)
    levels.rgb = LevelRange(0,255,155,230,18)
    var curves = PixelCurves()
    _ = curves.green.add(107,181)
    for kind in [a.LEVELS,a.CURVES,a.EQUALIZE]:
        var amount = 71 if kind == a.EQUALIZE else 0
        plane.begin(alpha_locked=True)
        var edit = a.PixelAdjustment(plane,kind,amount,levels,curves)
        assert not edit.advance(plane,1) and not edit.histogram.ready
        while not edit.advance(plane,1):
            pass
        var expected = List[UInt32]()
        for y in range(plane.height):
            for x in range(plane.width):
                expected.append(plane.sample(x,y))
        plane.cancel()
        plane.begin(alpha_locked=True,selection=full)
        var rows = a.PixelAdjustment(plane,kind,amount,levels,curves)
        while not rows.advance(plane,3):
            pass
        assert edit.histogram.ready and rows.histogram.ready
        for channel in range(4):
            for i in range(256):
                assert edit.histogram.weight(channel,i) == rows.histogram.weight(channel,i)
        for y in range(plane.height):
            for x in range(plane.width):
                assert plane.sample(x,y) == expected[y*plane.width+x]
        plane.cancel()
    print("Passed packed histogram spans and direct vs selected Levels, Curves and Equalize")


def refresh(mut plane: PixelPlane) raises:
    var edit = a.PixelAdjustment(plane,a.LEVELS,0)
    plane.begin()
    assert edit.advance(plane,5) and edit.histogram.ready
    plane.cancel()
    for channel in range(2):
        plane.begin()
        var levels = PixelLevels()
        if channel:
            levels.blue = LevelRange(0,255,100,255,0)
        else:
            levels.red = LevelRange(0,255,100,255,0)
        edit.remap(plane,levels)
        assert edit.advance(plane,5)
        var mask = UInt32(0x0000FF00) if channel else UInt32(0xFF000000)
        for x in range(plane.width):
            assert plane.sample(x,1) == (plane.sample(x,1,False) ^ mask)
        plane.cancel()
    var equal = a.PixelAdjustment(plane,a.EQUALIZE,100)
    var previous = List[UInt8]()
    for strength in [100,23]:
        plane.begin()
        equal.equalize_strength(strength)
        while not equal.advance(plane,2):
            pass
        var table = equal.finished_lookup(plane)
        assert len(table) == 768 and table != previous
        previous = table.copy()
        for x in range(plane.width):
            var old = plane.sample(x,1,False)
            var result = plane.sample(x,1)
            for c in range(3):
                var shift = UInt32(8+8*c)
                assert (result >> shift) & 255 == UInt32(table[256*c+Int((old >> shift) & 255)])
        plane.cancel()


def main() raises:
    histogram_paths()
    var plane = PixelPlane(257,3,10*TILE_BYTES)
    plane.begin()
    for x in range(plane.width):
        var rgb = UInt32(((x & 255)<<24) | (((x*3) & 255)<<16) | (((x*7) & 255)<<8))
        plane.put(x,0,rgb | 255)
        plane.put(x,1,rgb | 78)
        plane.put(x,2,rgb)
    plane.install_initial()
    no_room()
    refresh(plane)
    for kind in [a.NEGATIVE,a.POSTERIZE,a.CONTRAST,a.EXPOSURE,a.EQUALIZE]:
        compare_rows(plane,a.PixelAdjustment(plane,kind,100 if kind == a.NEGATIVE else 22))
    compare_rows(plane,a.PixelAdjustment(plane,a.TEMPERATURE,0,temperature=PixelTemperature(3400,7800)))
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
