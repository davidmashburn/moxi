"""Compare symmetric tips on RGBA and mask planes in one transaction."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_channel import ChannelRef, PixelChannel
from moxi.pixel_mask import LayerMask
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi_vector.symmetry import Mirror, MAX_SPOKES
from moxi_vector.pixel_symmetry import PixelSymmetry


def grid() raises:
    var plane = PixelPlane(130,132,32*TILE_BYTES)
    var pencil = PixelBrush.start(1,0x12345680,pencil=True)
    var tips = PixelSymmetry(pencil,Mirror.BOTH,65,66)
    plane.begin()
    tips.draw(plane,1,2)
    tips.draw(plane,64,2)
    for y in [2,129]:
        for x in range(130):
            if 1 <= x <= 128:
                assert plane.sample(x,y) == 0x12345680
            else:
                assert not plane.sample(x,y)
    assert not plane.sample(128,130)
    assert plane.commit() and plane.undo() and not plane.tile_count()
    assert plane.redo() and plane.sample(128,129) == 0x12345680
    # A fractional selection weights each destination independently.
    tips = PixelSymmetry(PixelBrush.start(1,0xFFFFFFFF,erase=True),Mirror.X,65,66)
    plane.begin(selection=PixelMarquee(0,2,128.5,3,False,False))
    tips.draw(plane,1.5,2.5)
    assert not (plane.sample(1,2) & 255)
    assert (plane.sample(128,2) & 255) == 64
    assert plane.commit() and plane.undo()
    # Offset pivot, diagonal axis and a source outside the layer.
    tips = PixelSymmetry(pencil,Mirror.Y,40,20,45)
    plane.begin()
    tips.draw(plane,33,4)
    assert plane.sample(24,13) == 0x12345680
    plane.cancel()
    tips = PixelSymmetry(pencil,Mirror.X,-5,0)
    plane.begin()
    tips.draw(plane,-12,4)
    assert plane.sample(1,4) == 0x12345680
    plane.cancel()
    assert plane.can_redo()


def pressure() raises:
    var plane = PixelPlane(129,129,32*TILE_BYTES)
    var soft = PixelBrush.start(23,0xC0402080,hardness=25)
    var tips = PixelSymmetry(soft,Mirror.radial(4,True),64.5,64.5)
    plane.begin()
    tips.draw(plane,64.5,64.5,0.25)
    tips.draw(plane,111.5,64.5,1)
    # (2.875+0.5)/9.25 coverage at the tip's initial quarter pressure.
    assert plane.sample(64,64) == 0xC040202F
    assert plane.sample(111,64) == 0xC0402080
    # One sweep per arm. Coincident reflections must not build opacity.
    var single = PixelPlane(129,129,32*TILE_BYTES)
    single.begin()
    soft.draw(single,64.5,64.5,0.25)
    soft.draw(single,111.5,64.5,1)
    for y in range(129):
        for x in range(129):
            var value = plane.sample(x,y)
            assert value == plane.sample(128-y,x)
            if x >= 80:
                assert value == single.sample(x,y)
    assert plane.commit() and plane.undo() and not plane.tile_count()
    single.cancel()


def mask() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,4*TILE_BYTES)
    plane.install_mask(LayerMask(ChannelRef(PixelChannel(MAX_SIDE,MAX_SIDE,True))))
    var tips = PixelSymmetry(PixelBrush.start(1,128,pencil=True),Mirror.BOTH,Float64(MAX_SIDE)/2,Float64(MAX_SIDE)/2)
    plane.begin(selection=PixelMarquee(0,0,Float64(MAX_SIDE)-0.5,MAX_SIDE,False,False))
    plane.begin_mask(False)
    tips.draw(plane,0,0)
    tips.draw(plane,0,0)
    var frozen = plane.seal_mask()
    assert frozen.tiles() == 4 and not plane.tile_count()
    for y in [0,MAX_SIDE-1]:
        assert frozen.coverage(0,y,0) == 128
        assert frozen.coverage(MAX_SIDE-1,y,0) == 64
    plane.cancel()
    assert not plane.payload_bytes()


def refusals() raises:
    var brush = PixelBrush.start(1,0xFFFFFFFF)
    for mode in [Mirror.OFF,Mirror(-1),Mirror.radial(MAX_SPOKES+1),Mirror.radial(1,True)]:
        var failed = False
        try:
            _ = PixelSymmetry(brush,mode,0,0)
        except:
            failed = True
        assert failed
    # The original fits, the second tile does not. Preserve redo.
    var plane = PixelPlane(130,1,3*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0xBADCAFFF)
    assert plane.commit() and plane.undo()
    var tips = PixelSymmetry(brush,Mirror.X,65,0)
    var failed = False
    plane.begin()
    try:
        tips.draw(plane,1.5,0.5)
    except:
        failed = True
    assert failed and not plane.commit() and plane.can_redo()
    assert not plane.tile_count() and plane.redo()
    # Each individual sweep fits the span limit. Together they exceed
    # it, even when the two images overlap on an empty eraser target.
    var large = PixelPlane(8192,128,2*TILE_BYTES)
    tips = PixelSymmetry(PixelBrush.start(96,0xFFFFFFFF,erase=True),Mirror.X,4096,64)
    large.begin()
    tips.draw(large,100,64)
    failed = False
    try:
        tips.draw(large,8092,64)
    except:
        failed = True
    assert failed and not large.commit() and not large.payload_bytes()


def main() raises:
    grid()
    pressure()
    mask()
    refusals()
    print("Pixel symmetry passed grid ties, independent sweeps, pressure, masks, selection and rollback")
