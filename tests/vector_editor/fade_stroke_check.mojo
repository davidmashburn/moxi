"""Distance fades track the stroke, independent of event and guide boundaries."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_fade import BrushFade, OPACITY, SIZE, BOTH, REPEAT, TRIANGLE
from moxi.pixel_jitter import BrushJitter
from moxi.pixel_mask import LayerMask
from moxi.pixel_nib import PixelNib
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.airbrush import Airbrush
from moxi_vector.bezier import BezierPath
from moxi_vector.guide_stroke import GuideStroke
from moxi_vector.pixel_guide import PixelGuide
from moxi_vector.pixel_symmetry import PixelSymmetry, OpacityPressure
from moxi_vector.symmetry import Mirror


def ramp(steps: Int) raises -> PixelPlane:
    var plane = PixelPlane(256,64,16*TILE_BYTES)
    var ink = PixelBrush.start(10,0xFF0088FF,pencil=True)
    var pen = PixelSymmetry(ink,Mirror.X,128,0,spacing=55,opacity=OpacityPressure(0),
                            jitter=BrushJitter(75,44),fade=BrushFade(BOTH,33,REPEAT,True))
    plane.begin()
    for i in range(steps+1):
        var t = Float64(i)/Float64(steps)
        pen.draw(plane,10+99*t,32,1-.5*t,end=i == steps)
    assert plane.commit() and plane.undo() and not plane.tile_count() and plane.redo()
    return plane^


def packets() raises:
    var sparse = ramp(1)
    var dense = ramp(99)
    var count = 0
    for y in range(64):
        for x in range(128):
            var p = sparse.sample(x,y)
            assert p == dense.sample(x,y) and p == sparse.sample(255-x,y)
            count += Int(p != 0)
    assert count > 100


def mask_and_guide() raises:
    var plane = PixelPlane(128,64,16*TILE_BYTES)
    var mask = PixelPlane(128,64,16*TILE_BYTES)
    mask.install_mask(LayerMask(ChannelRef(PixelChannel(128,64,True))))
    var brush = PixelBrush.start(1,255,pencil=True)
    var fade = BrushFade(OPACITY,32,TRIANGLE)
    var pen = PixelSymmetry(brush,Mirror.OFF,0,0,fade=fade)
    var path = BezierPath()
    path.append_line(8,4)
    path.append_line(88,4)
    path.append_line(88,52)
    var guide = PixelGuide(path,0,0)
    var job = GuideStroke(guide,brush,fade=fade)
    plane.begin()
    mask.begin()
    mask.begin_mask(False)
    while not job.advance(plane):
        pass
    pen.draw(mask,8,4)
    pen.draw(mask,88,4)
    pen.draw(mask,88,52)
    var change = mask.seal_mask()
    for i in range(129):
        var x = min(88,8+i)
        var y = 4+max(0,i-80)
        var alpha = (255*(32-abs(32-i%64))+16)//32
        assert Int(plane.sample(x,y) & 255) == alpha
        assert Int(change.coverage(x,y,0)) == alpha
    mask.cancel()
    plane.cancel()
    # Each disconnected guide contour gets an independent distance origin.
    plane.begin()
    _ = pen.guide_point(plane,0,0,True)
    _ = pen.guide_point(plane,16,0,False)
    _ = pen.guide_point(plane,64,0,True)
    _ = pen.guide_point(plane,80,0,False)
    assert not plane.sample(64,0) and (plane.sample(80,0) & 255) == 128
    plane.cancel()


def spray() raises:
    var plane = PixelPlane(64,32,8*TILE_BYTES)
    var expected = PixelPlane(64,32,8*TILE_BYTES)
    var brush = PixelBrush.start(10,0xFF2255FF)
    var pen = PixelSymmetry(brush,Mirror.OFF,0,0,spacing=200,air=Airbrush(128,10),
                            fade=BrushFade(OPACITY,32))
    plane.begin()
    expected.begin()
    pen.draw(plane,10,16,now=1)
    pen.draw(plane,26,16,now=200_000_001)
    pen.hold(plane,400_000_001)
    var work = 0
    _ = brush.dab(expected,18,16,1,PixelNib(),work,128,64)
    for _ in range(3):
        _ = brush.dab(expected,26,16,1,PixelNib(),work,128,128)
    for y in range(32):
        for x in range(64):
            assert plane.sample(x,y) == expected.sample(x,y)
    plane.cancel()
    expected.cancel()


def width_and_limits() raises:
    var plane = PixelPlane(128,32,8*TILE_BYTES)
    var brush = PixelBrush.start(8,255,pencil=True)
    var pen = PixelSymmetry(brush,Mirror.OFF,0,0,spacing=200,steady=8,
                            fade=BrushFade(SIZE,32))
    plane.begin()
    pen.draw(plane,16,16)
    pen.draw(plane,40,16)
    assert (plane.sample(32,17) & 255) and not plane.sample(32,18)
    pen.draw(plane,48,16,end=True)
    assert (plane.sample(48,19) & 255) and not plane.sample(48,20)
    plane.cancel()
    var failed = False
    try:
        _ = PixelSymmetry(brush,Mirror.OFF,0,0,fade=BrushFade(SIZE,0))
    except:
        failed = True
    assert failed
    var fast = PixelSymmetry(brush,Mirror.OFF,0,0,fade=BrushFade(OPACITY,16,reverse=True))
    plane.begin()
    fast.draw(plane,16,16)
    failed = False
    try:
        fast.draw(plane,6000,16)
    except:
        failed = True
    assert failed and not plane.payload_bytes()


def main() raises:
    packets()
    mask_and_guide()
    spray()
    width_and_limits()
    print("Stroke fades passed packet splits, mirror, jitter, pressure, mask, guide, spray, history and limits")
