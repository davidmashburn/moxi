"""Perspective cloning reads immutable pixels, including across sparse tile seams."""
from moxi.pixel_lasso import PixelVertex
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_brush import PixelBrush
from moxi.pixel_perspective import ClonePlane, clone_sample
from moxi.pixel_tiles import MAX_SIDE, PixelPlane, TILE_BYTES


def tilted() raises -> ClonePlane:
    return ClonePlane(PixelVertex(0.5,0.5),PixelVertex(128.5,0.5),
                      PixelVertex(96.5,64.5),PixelVertex(32.5,64.5))


def seam() raises:
    # At the top, moving one destination pixel samples half a pixel along
    # a strip across the middle of the surface.
    var plane = PixelPlane(150,128,16*TILE_BYTES)
    plane.begin()
    plane.put(63,64,0xFF0000FF)
    plane.put(64,64,0x00FF0000)
    plane.put(65,64,0x0000FFFF)
    assert plane.commit()
    var shift = tilted().shift(PixelVertex(63.5,64.5),PixelVertex(62.5,0.5))
    assert clone_sample(plane,shift,63,0) == 0xFF000080
    assert clone_sample(plane,shift,64,0) == 0x00FF0000
    assert clone_sample(plane,shift,65,0) == 0x0000FF80
    assert not clone_sample(plane,shift,65,128)
    var brush = PixelBrush.clone(1,255,1,64)
    brush.projection = shift
    plane.begin()
    brush.draw(plane,62.5,0.5)
    brush.draw(plane,66.5,0.5)
    brush.draw(plane,62.5,0.5)
    assert plane.sample(62,0) == 0xFF0000FF
    assert plane.sample(63,0) == 0xFF000080
    assert not plane.sample(64,0)  # Transparent green contributes no paint.
    assert plane.sample(65,0) == 0x0000FF80
    assert plane.sample(66,0) == 0x0000FFFF
    assert plane.commit() and plane.undo() and plane.redo() and plane.undo()
    plane.begin(selection=PixelMarquee(62.5,0,64,1,False,False))
    brush.lift()
    brush.draw(plane,62.5,0.5)
    brush.draw(plane,66.5,0.5)
    assert plane.sample(62,0) == 0xFF000080 and not plane.sample(66,0)
    plane.cancel()
    assert plane.can_redo() and not plane.sample(63,0)


def overlap() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,16*TILE_BYTES)
    plane.begin()
    for i in range(130):
        plane.put(i,12,(UInt32(i)<<24) | 255)
    assert plane.commit()
    var surface = ClonePlane(PixelVertex(0,0),PixelVertex(32,0),PixelVertex(36,12),PixelVertex(4,12))
    var brush = PixelBrush.clone(1,255,-3,0)
    brush.projection = surface.shift(PixelVertex(0.5,12.5),PixelVertex(3.5,12.5))
    plane.begin()
    brush.draw(plane,0.5,12.5)
    brush.draw(plane,129.5,12.5)
    for i in range(130):
        var source = i if i < 3 else i-3
        assert plane.sample(i,12) == plane.sample(source,12,False)
    var failed = False
    try:
        brush.draw(plane,120000.5,12.5)
    except:
        failed = True
    assert failed and not plane.pending_count()
    assert plane.sample(65,12) == 0x410000FF


def main() raises:
    seam()
    overlap()
    print("Perspective clone alpha, tile seams, selection, pre-stroke source, limits and history passed")
