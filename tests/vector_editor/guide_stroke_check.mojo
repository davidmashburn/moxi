"""Stroke a vector guide in one pixel transaction with bounded work."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_texture import PixelTexture, GRAIN
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES
from moxi_vector.airbrush import Airbrush
from moxi_vector.bezier import BezierPath
from moxi_vector.guide_stroke import GuideStroke
from moxi_vector.pixel_angle import NibSettings, FIXED
from moxi_vector.pixel_guide import PixelGuide
from moxi_vector.symmetry import Mirror


def paint(mut stroke: GuideStroke, mut plane: PixelPlane) raises:
    while not stroke.advance(plane):
        pass
    assert stroke.advance(plane)


def line() raises -> PixelGuide:
    var path = BezierPath()
    path.append_line(0.5,0.5)
    path.append_line(150.5,0.5)
    path.append_line(150.5,28.5)
    return PixelGuide(path,10,20)


def preview() raises:
    var guide = line()
    var ink = PixelBrush.start(1,0x123456FF,pencil=True)
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,32*TILE_BYTES)
    var stroke = GuideStroke(guide,ink,5,-2)
    plane.begin(selection=PixelMarquee(63.5,0,150,80,False,False))
    assert not stroke.advance(plane)
    paint(stroke,plane)
    assert not plane.sample(62,22) and plane.sample(63,22) == 0x12345680
    assert plane.sample(64,22) == ink.color and not plane.sample(150,22)
    assert not plane.sample(64,22,False)
    plane.cancel()
    assert not plane.payload_bytes()
    stroke = GuideStroke(guide,ink,5,-2)
    plane.begin()
    paint(stroke,plane)
    for x in range(5,156):
        assert plane.sample(x,22) == ink.color
    assert plane.sample(155,50) == ink.color and not plane.sample(80,36)
    assert plane.commit() and plane.tile_count() == 3
    assert plane.undo() and not plane.tile_count() and plane.redo()
    stroke = GuideStroke(guide,PixelBrush.start(7,0xFFFFFFFF,pencil=True),5,-2)
    plane.begin(alpha_locked=True)
    paint(stroke,plane)
    assert plane.sample(80,22) == 0xFFFFFFFF and not plane.sample(80,23)
    plane.cancel()
    assert plane.sample(80,22) == ink.color


def ring(mut path: BezierPath, x: Float64) raises:
    var first = path.count()
    path.append_line(x,4.5)
    path.append_line(x+10,4.5)
    path.append_line(x+10,14.5)
    path.append_line(x,14.5)
    path.close_loop(first)


def contours() raises:
    var path = BezierPath()
    ring(path,10.5)
    ring(path,61.5)
    path.set_closed(True)
    var guide = PixelGuide(path)
    var ink = PixelBrush.start(1,255,pencil=True)
    var plane = PixelPlane(256,32,16*TILE_BYTES)
    for spacing in [0,200]:
        var stroke = GuideStroke(guide,ink,5,0,Mirror.X,133,0,spacing=spacing)
        plane.begin()
        paint(stroke,plane)
        for x in [5,56]:
            for i in range(11):
                var a = UInt32(255 if not spacing or i%2 == 0 else 0)
                assert plane.sample(x+i,4) == a and plane.sample(255-x-i,4) == a
                assert plane.sample(x,4+i) == a and plane.sample(255-x,4+i) == a
        for x in range(16,56):
            assert not plane.sample(x,4) and not plane.sample(255-x,4)
        plane.cancel()


def impressions() raises:
    var guide = line()
    var plane = PixelPlane(256,64,16*TILE_BYTES)
    var grain = PixelTexture(GRAIN,80,1)
    var brush = PixelBrush.start(1,255,pencil=True,texture=grain)
    var stroke = GuideStroke(guide,brush,spacing=200,air=Airbrush(128,60))
    plane.begin()
    paint(stroke,plane)
    for x in range(10,161):
        var alpha = Int(grain.apply(x,20,255))
        var expected = (alpha*128+127)//255 if x%2 == 0 else 0
        assert plane.sample(x,20) == UInt32(expected)
    plane.cancel()
    stroke = GuideStroke(guide,PixelBrush.start(17,255,pencil=True),shape=NibSettings(FIXED,20,0))
    plane.begin()
    paint(stroke,plane)
    assert plane.sample(3,20) and not plane.sample(10,24)
    plane.cancel()


def limits() raises:
    var guide = line()
    var plane = PixelPlane(256,64,16*TILE_BYTES)
    var brush = PixelBrush.start(3,255,pencil=True)
    for memory in [False,True]:
        var stroke = GuideStroke(guide,brush,budget=50000 if memory else 60)
        plane.begin(available=0 if memory else 16*TILE_BYTES)
        var failed = False
        try:
            paint(stroke,plane)
        except:
            failed = True
        assert failed and not plane.payload_bytes() and not plane.sample(10,20)
        failed = False
        try:
            _ = stroke.advance(plane)
        except:
            failed = True
        assert failed


def main() raises:
    preview()
    contours()
    impressions()
    limits()
    print("Guide previews, origins, clipping, locks, mirrors, spacing, texture, spray and rollback passed")
