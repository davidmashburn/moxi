"""A fixed clone repeats the original neighborhood, including across tile seams."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.pixel_symmetry import PixelSymmetry
from moxi_vector.symmetry import Mirror


def patch() raises:
    var plane = PixelPlane(160,80,32*TILE_BYTES)
    plane.begin()
    plane.put(63,5,0xFF0000FF)
    plane.put(64,5,0x00FF00FF)
    plane.put(65,5,0x0000FFFF)
    assert plane.commit()
    var brush = PixelBrush.fixed_clone(3,255,64,5)
    var tips = PixelSymmetry(brush,Mirror.OFF,0,0,spacing=200)
    plane.begin()
    tips.draw(plane,58.5,64.5)
    tips.draw(plane,82.5,64.5)
    for x in range(57,84):
        var i = (x-57)%6
        var expected = UInt32(0xFF0000FF if i == 0 else 0x00FF00FF if i == 1 else 0x0000FFFF if i == 2 else 0)
        assert plane.sample(x,64) == expected
    assert plane.commit() and plane.undo() and not plane.sample(64,64)
    assert plane.redo() and plane.sample(65,64) == 0x0000FFFF
    # Stamp over the source, then sample it again. No feedback.
    plane.begin()
    brush.draw(plane,65.5,5.5)
    assert plane.sample(64,5) == 0xFF0000FF
    brush.draw(plane,88.5,5.5)
    assert plane.sample(88,5) == 0x00FF00FF
    plane.cancel()
    # Automatic spacing is at least one pixel. At the initial center
    # the red left edge of the second stamp replaces the green center.
    tips = PixelSymmetry(brush,Mirror.OFF,0,0)
    plane.begin()
    tips.draw(plane,10.5,12.5)
    tips.draw(plane,11.5,12.5)
    assert plane.sample(10,12) == 0xFF0000FF
    assert plane.sample(11,12) == 0x00FF00FF
    plane.cancel()
    plane.begin(selection=PixelMarquee(10.5,12,12,13,False,False))
    brush.draw(plane,10.5,12.5)
    assert plane.sample(10,12) == 0x00FF0080
    assert not plane.sample(9,12)
    plane.cancel()


def across() raises:
    var planes = List[PixelPlane]()
    planes.append(PixelPlane(70,12,16*TILE_BYTES))
    planes.append(PixelPlane(160,80,32*TILE_BYTES))
    planes[0].begin()
    planes[0].put(63,5,0xFF0000FF)
    planes[0].put(64,5,0x00FF00FF)
    planes[0].put(65,5,0x0000FFFF)
    assert planes[0].commit()
    planes[0].begin()
    planes[0].put(64,5,0xFFFF00FF)
    var before = planes[0].payload_bytes()
    var brush = PixelBrush.fixed_clone(3,255,64,5)
    var tips = PixelSymmetry(brush,Mirror.OFF,0,0,spacing=200)
    planes[1].begin(selection=PixelMarquee(60,64,84,65,False,False))
    tips.draw_from(planes,1,0,58.5,64.5)
    tips.draw_from(planes,1,0,82.5,64.5)
    for x in range(57,84):
        var i = (x-57)%6
        var expected = UInt32(0xFF0000FF if i == 0 else 0x00FF00FF if i == 1 else 0x0000FFFF if i == 2 else 0)
        assert planes[1].sample(x,64) == (expected if x >= 60 else UInt32(0))
    assert planes[1].commit() and planes[1].undo() and not planes[1].sample(64,64)
    assert planes[1].redo() and planes[1].sample(65,64) == 0x0000FFFF
    tips = PixelSymmetry(brush,Mirror.OFF,0,0)
    planes[1].begin()
    tips.draw_from(planes,1,0,10.5,20.5)
    assert planes[1].sample(10,20) == 0x00FF00FF
    var failed = False
    try:
        tips.draw_from(planes,1,0,10000,20.5)
    except:
        failed = True
    assert failed and len(planes) == 2 and not planes[1].sample(10,20)
    assert planes[0].payload_bytes() == before and planes[0].sample(64,5) == 0xFFFF00FF
    planes[0].cancel()
    assert planes[0].sample(64,5) == 0x00FF00FF
    planes[1].begin()
    planes[1].cancel()


def pressure() raises:
    var plane = PixelPlane(160,80,32*TILE_BYTES)
    plane.begin()
    for i in range(5):
        plane.put(i,0,0xAB4612FF)
    assert plane.commit()
    var brush = PixelBrush.fixed_clone(10,128,0,0)
    for count in [1,7,100]:
        var tips = PixelSymmetry(brush,Mirror.OFF,0,0,spacing=100)
        plane.begin()
        for i in range(count+1):
            var t = Float64(i)/Float64(count)
            tips.draw(plane,10+100*t,30,0.1+0.9*t)
        assert plane.sample(10,30) == 0xAB461280
        assert not plane.sample(11,30)
        assert plane.sample(64,30) == 0
        assert plane.sample(114,30) == 0xAB461280
        assert not plane.sample(109,30)  # Left of the source layer.
        assert not plane.sample(110,31)  # Transparent source.
        plane.cancel()
    var limited = PixelSymmetry(brush,Mirror.OFF,0,0)
    plane.begin()
    limited.draw(plane,10,30)
    var failed = False
    try:
        limited.draw(plane,10000,30)
    except:
        failed = True
    assert failed and not plane.sample(10,30)
    plane.begin()
    plane.cancel()


def main() raises:
    patch()
    across()
    pressure()
    print("Passed anchored source, spacing, pressure, overlap, clipping, selection, history and work limit")
