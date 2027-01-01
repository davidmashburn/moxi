"""Exercise sampled tips through the real pixel transaction and guide paths."""
from moxi import pixel_texture as tx
from moxi.pixel_brush import PixelBrush
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_mask import LayerMask
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_nib import PixelNib
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.bezier import BezierPath
from moxi_vector.guide_stroke import GuideStroke
from moxi_vector.pixel_angle import NibSettings, FIXED, FOLLOW, PEN, interpolate
from moxi_vector.pixel_guide import PixelGuide
from moxi_vector.pixel_symmetry import PixelSymmetry
from moxi_vector.symmetry import Mirror
from moxi_vector.tilt import TiltNib


comptime INK = 0x255589FF


def asymmetry() raises -> tx.PixelTexture:
    var plane = PixelPlane(3,3,4*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x000000FF)
    plane.put(2,0,0xFFFFFFFF)
    plane.put(0,1,0x00000080)
    assert plane.commit()
    var pattern = PixelPattern(plane,PixelMarquee(0,0,3,3,False,False))
    var texture = tx.PixelTexture(tx.DARKNESS,0,2,pattern)
    texture.set_stamp(True)
    assert texture.active() and texture.valid()
    return texture


def paint(texture: tx.PixelTexture) raises:
    var plane = PixelPlane(131,70,32*TILE_BYTES)
    var brush = PixelBrush.start(3,INK,pencil=True,texture=texture)
    var tips = PixelSymmetry(brush,Mirror.BOTH,65.5,35)
    plane.begin()
    tips.draw(plane,64.2,4.9)
    assert plane.sample(63,3) == INK and plane.sample(63,4) == 0x25558980
    assert not plane.sample(64,4) and not plane.sample(65,3)
    for y in range(35):
        for x in range(65):
            assert plane.sample(x,y) == plane.sample(130-x,y)
            assert plane.sample(x,y) == plane.sample(x,69-y)
    assert plane.commit() and plane.undo() and not plane.tile_count() and plane.redo()
    var erase = PixelBrush.start(3,0,True,texture=texture)
    plane.begin()
    erase.draw(plane,64.5,4.5)
    assert not (plane.sample(63,3) & 255) and plane.sample(63,4) == 0x25558940
    plane.cancel()
    assert plane.sample(63,3) == INK
    plane.install_mask(LayerMask(ChannelRef(PixelChannel(131,70,True))))
    plane.begin(selection=PixelMarquee(63.5,0,68,10,False,False))
    plane.begin_mask(False)
    brush.draw(plane,64.5,4.5)
    var mask = plane.seal_mask()
    assert mask.coverage(63,3,0) == 128 and mask.coverage(63,4,0) == 64
    assert not mask.coverage(65,3,0)
    plane.cancel()
    assert plane.sample(63,3) == INK


def angles(texture: tx.PixelTexture) raises:
    var plane = PixelPlane(32,32,8*TILE_BYTES)
    var brush = PixelBrush.start(3,INK,texture=texture)
    plane.begin()
    assert NibSettings(FIXED,100,90).resolve(TiltNib(-1,0,1),True).x == 0
    assert NibSettings(FIXED,100,180).resolve(TiltNib(-1,0,1),True).y == 0
    var fixed = PixelSymmetry(brush,Mirror.OFF,0,0,shape=NibSettings(FIXED,100,90))
    fixed.draw(plane,5.5,5.5)
    assert plane.sample(6,4) == INK and plane.sample(5,4) == 0x25558980
    var follow = PixelSymmetry(brush,Mirror.OFF,0,0,spacing=200,shape=NibSettings(FOLLOW,100,0))
    follow.draw(plane,12.5,5.5)
    follow.draw(plane,12.5,11.5)
    follow.draw(plane,6.5,11.5)
    assert plane.sample(11,4) == INK and plane.sample(13,10) == INK
    assert plane.sample(7,12) == INK and not plane.sample(5,10)
    var pen = PixelSymmetry(brush,Mirror.OFF,0,0,shape=NibSettings(PEN,100))
    pen.draw(plane,20.5,20.5,pen=TiltNib(-1,0,1))
    assert plane.sample(21,21) == INK and plane.sample(21,20) == 0x25558980
    var halfway = interpolate(PixelNib(),PixelNib(-0.6,0.8),0.5,True)
    assert halfway.y > 0.89 and halfway.x > 0.44
    plane.cancel()


def path(texture: tx.PixelTexture) raises:
    var plane = PixelPlane(156,32,24*TILE_BYTES)
    var other = PixelPlane(156,32,24*TILE_BYTES)
    var brush = PixelBrush.start(12,INK,texture=texture)
    for ramp in [False,True]:
        var tips = PixelSymmetry(brush,Mirror.OFF,0,0,spacing=150)
        plane.begin()
        other.begin()
        tips.draw(plane,7,16,0.25 if ramp else 1.0)
        tips.draw(plane,151,16,1,end=True)
        if ramp:
            var split = PixelSymmetry(brush,Mirror.OFF,0,0,spacing=150)
            for i in range(33):
                split.draw(other,7+4.5*Float64(i),16,0.25+0.75*Float64(i)/32)
            assert not plane.sample(1,10) and plane.sample(145,10) == INK
        else:
            var line = BezierPath()
            line.append_line(7,16)
            line.append_line(151,16)
            var trace = GuideStroke(PixelGuide(line,0,0),brush,spacing=150)
            while not trace.advance(other):
                pass
            assert plane.sample(1,10) == INK and not plane.sample(15,10)
        for y in range(32):
            for x in range(156):
                assert plane.sample(x,y) == other.sample(x,y)
        plane.cancel()
        other.cancel()

    # Without an explicit interval the guide still emits intermediate marks.
    var across = BezierPath()
    across.append_line(7,16)
    across.append_line(151,16)
    var auto = GuideStroke(PixelGuide(across,0,0),brush)
    plane.begin()
    while not auto.advance(plane):
        pass
    for x in range(1,149):
        assert (plane.sample(x,10) & 255) != 0
    plane.cancel()
    plane.begin()
    var work = 0
    _ = brush.dab(plane,7,16,1,PixelNib(),work,strength=128)
    assert plane.sample(1,10) == 0x25558980 and work > 0
    work = 1 << 20
    try:
        _ = brush.dab(plane,7,16,1,PixelNib(),work)
        assert False
    except:
        assert not plane.pending_count() and not plane.sample(1,10)
    plane.begin()
    plane.cancel()


def main() raises:
    var texture = asymmetry()
    paint(texture)
    angles(texture)
    path(texture)
    texture.kind = tx.ALPHA
    assert not texture.valid()
    texture.set_stamp(True)
    var brush = PixelBrush.start(3,INK,texture=texture)
    texture.set_stamp(False)
    assert not texture.active()
    var plane = PixelPlane(3,3,4*TILE_BYTES)
    plane.begin()
    brush.draw(plane,1.5,1.5)
    assert plane.sample(2,0) == INK and plane.sample(0,0) == INK
    plane.cancel()
    print("Passed sampled paint, mask, erase, undo, mirror, direction, pressure, spacing, guide and work budget")
