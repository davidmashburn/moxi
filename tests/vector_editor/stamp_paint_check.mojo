"""Exercise stamp colors through selection, peak coverage, spray and layer history."""
from moxi import pixel_texture as tx
from moxi.pixel_brush import PixelBrush
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_mask import LayerMask
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_nib import PixelNib
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.pixel_symmetry import PixelSymmetry
from moxi_vector.symmetry import Mirror


comptime RED: UInt32 = 0xFF0000FF
comptime BLUE: UInt32 = 0x0000FF80
comptime GREEN: UInt32 = 0x00FF00FF


def sample() raises -> tx.PixelTexture:
    var src = PixelPlane(3,3,4*TILE_BYTES)
    src.begin()
    src.put(0,0,RED)
    src.put(1,0,BLUE)
    src.put(2,0,GREEN)
    src.put(0,1,0x123456FF)
    assert src.commit()
    var box = PixelMarquee(0,0,3,3,False,False)
    var texture = tx.PixelTexture(tx.ALPHA,pattern=PixelPattern(src,box))
    texture.set_stamp(True,colored=True)
    assert texture.valid() and texture.tip.colored()
    return texture


def main() raises:
    var texture = sample()
    var plane = PixelPlane(133,66,36*TILE_BYTES)
    var brush = PixelBrush.start(3,0x135468FF,texture=texture)
    var mirror = PixelSymmetry(brush,Mirror.X,66.5,33)
    plane.begin()
    mirror.draw(plane,64.5,64.5)
    assert plane.sample(63,63) == RED and plane.sample(64,63) == BLUE and plane.sample(65,63) == GREEN
    assert plane.sample(69,63) == RED and plane.sample(68,63) == BLUE and plane.sample(67,63) == GREEN
    assert plane.sample(63,64) == 0x123456FF and plane.sample(69,64) == 0x123456FF
    assert plane.commit() and plane.undo() and not plane.tile_count() and plane.redo()
    plane.begin()
    # A half-strength blue mark on red, then red returns to the original.
    brush.draw(plane,63.5,64.5)
    assert plane.sample(63,63) == 0x7F0080FF
    brush.draw(plane,64.5,64.5)
    assert plane.sample(63,63) == RED
    # Equal strength retains the first color in the gesture.
    assert plane.sample(64,63) == GREEN
    brush.draw(plane,62.5,64.5)
    assert plane.sample(63,63) == RED
    plane.cancel()
    assert plane.sample(64,63) == BLUE
    plane.begin(alpha_locked=True)
    brush.draw(plane,65.5,64.5)
    assert plane.sample(64,63) == 0xFF000080 and not plane.sample(66,63)
    plane.cancel()
    var work = 0
    var faint = PixelBrush.start(3,0xCCDDEE80,texture=texture)
    var box = PixelMarquee(62.5,0,132,32,False,False)
    plane.begin(selection=box)
    _ = faint.dab(plane,63.5,4.5,1,PixelNib(),work,strength=128)
    assert plane.sample(62,3) == 0xFF000020 and plane.sample(63,3) == 0x0000FF20
    assert plane.sample(64,3) == 0x00FF0040
    plane.cancel()
    plane.begin(selection=box)
    for _ in range(32):
        _ = faint.dab(plane,63.5,4.5,1,PixelNib(),work,flow=160)
    assert plane.sample(62,3) == 0xFF000040 and plane.sample(63,3) == BLUE
    plane.cancel()
    # With spray the latest contributing mark supplies the color.
    # Once the coverage reaches its ceiling the next mark is a no-op.
    plane.begin()
    _ = brush.dab(plane,64.5,4.5,1,PixelNib(),work,flow=128)
    assert plane.sample(63,3) == 0xFF000080
    _ = brush.dab(plane,63.5,4.5,1,PixelNib(),work,flow=128)
    assert plane.sample(63,3) == 0x0000FFA0
    _ = brush.dab(plane,62.5,4.5,1,PixelNib(),work,flow=255)
    assert plane.sample(63,3) == GREEN
    _ = brush.dab(plane,64.5,4.5,1,PixelNib(),work,flow=255)
    assert plane.sample(63,3) == GREEN
    plane.cancel()
    var erase = PixelBrush.start(3,0,True,texture=texture)
    plane.begin()
    erase.draw(plane,64.5,64.5)
    assert plane.sample(63,63) == 0xFF000000 and plane.sample(64,63) == 0x0000FF40
    plane.cancel()
    plane.install_mask(LayerMask(ChannelRef(PixelChannel(133,66,True))))
    plane.begin()
    plane.begin_mask(False)
    brush.draw(plane,64.5,64.5)
    var hide = plane.seal_mask()
    assert hide.coverage(63,63,0) == 255 and hide.coverage(64,63,0) == 128
    plane.cancel()
    texture.set_stamp(False)
    assert not texture.tip.active() and texture.valid()
    texture.set_stamp(True)
    assert not texture.tip.colored() and texture.tip.active()
    print("Passed sampled paint colors, reflection, history, selection, spray, alpha lock, masks and erase")
