"""Per-dab scatter across gesture sampling, mirroring, held spray, masks and guides."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_jitter import BrushJitter, MAX_JITTER
from moxi.pixel_mask import LayerMask
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.airbrush import Airbrush
from moxi_vector.bezier import BezierPath
from moxi_vector.guide_stroke import GuideStroke
from moxi_vector.pixel_angle import NibSettings, FIXED
from moxi_vector.pixel_guide import PixelGuide
from moxi_vector.pixel_symmetry import PixelSymmetry, OpacityPressure
from moxi_vector.symmetry import Mirror


def settings() raises:
    var stream = BrushJitter(MAX_JITTER)
    var one = stream.stroke()
    var two = stream.stroke()
    var check = BrushJitter(MAX_JITTER)
    var different = False
    var quadrants = 0
    var inside = 0
    for _ in range(1024):
        var x,y = one.offset(12)
        var x1,y1 = check.offset(12)
        var u,v = two.offset(12)
        assert x == x1 and y == y1 and x*x+y*y <= 24*24
        if x*x+y*y <= 12*12:
            inside += 1
        quadrants |= 1 << (Int(x>0)+2*Int(y>0))
        different |= x != u or y != v
    assert quadrants == 15 and different and 200 < inside < 320
    var disabled = BrushJitter()
    var x,y = disabled.offset(23)
    assert x == 0 and y == 0
    for invalid in [-1,MAX_JITTER+1]:
        var rejected = False
        try:
            _ = PixelSymmetry(PixelBrush.start(1,255),Mirror.X,64,0,jitter=BrushJitter(invalid))
        except:
            rejected = True
        assert rejected


def mirrored(steps: Int) raises -> PixelPlane:
    var plane = PixelPlane(320,64,32*TILE_BYTES)
    var pen = PixelSymmetry(PixelBrush.start(8,0xFA3400FF,pencil=True),Mirror.X,160,0,
                            spacing=125,opacity=OpacityPressure(0),jitter=BrushJitter(200,87))
    plane.begin()
    for i in range(steps+1):
        var t = Float64(i)/Float64(steps)
        pen.draw(plane,26+110*t,32,t,end=i == steps)
    assert plane.commit() and plane.undo() and not plane.tile_count() and plane.redo()
    return plane^


def packets() raises:
    var sparse = mirrored(1)
    var dense = mirrored(110)
    var displaced = False
    for y in range(64):
        for x in range(160):
            var pixel = sparse.sample(x,y)
            assert pixel == dense.sample(x,y) and pixel == dense.sample(319-x,y)
            if pixel:
                assert 12 <= y < 52
                displaced |= abs(y-32)>5
    assert displaced


def spray() raises:
    var plane = PixelPlane(64,64,8*TILE_BYTES)
    var expected = PixelPlane(64,64,8*TILE_BYTES)
    var brush = PixelBrush.start(6,255)
    var opts = BrushJitter(200)
    var tips = PixelSymmetry(brush,Mirror.OFF,0,0,air=Airbrush(128,10),jitter=opts)
    plane.begin()
    expected.begin()
    tips.draw(plane,31.5,31.5,now=1)
    tips.hold(plane,75_000_001)
    tips.hold(plane,400_000_001)
    var work = 0
    for _ in range(5):
        var dx,dy = opts.offset(6)
        _ = brush.spray(expected,31.5+dx,31.5+dy,1,128,work)
    for y in range(64):
        for x in range(64):
            assert plane.sample(x,y) == expected.sample(x,y)
    plane.cancel()
    expected.cancel()
    assert not plane.payload_bytes()


def guides() raises:
    var path = BezierPath()
    path.append_line(16,32)
    path.append_line(144,32)
    var guide = PixelGuide(path,0,0)
    var brush = PixelBrush.start(10,255)
    var shape = NibSettings(FIXED,50,45)
    var opts = BrushJitter(100)
    var job = GuideStroke(guide,brush,shape=shape,jitter=opts)
    var plane = PixelPlane(160,64,16*TILE_BYTES)
    var mask = PixelPlane(160,64,16*TILE_BYTES)
    mask.install_mask(LayerMask(ChannelRef(PixelChannel(160,64,True))))
    var region = PixelMarquee(32,0,96,64,False,False)
    plane.begin(selection=region)
    mask.begin(selection=region)
    mask.begin_mask(False)
    while not job.advance(plane):
        pass
    var tips = PixelSymmetry(brush,Mirror.OFF,0,0,shape=shape,jitter=opts)
    tips.draw(mask,16,32)
    tips.draw(mask,144,32,end=True)
    var stroke = mask.seal_mask()
    var painted = False
    for y in range(64):
        for x in range(160):
            var p = plane.sample(x,y)
            assert (p & 255) == UInt32(stroke.coverage(x,y,0))
            if p:
                assert 32 <= x < 96
                painted = True
    assert painted
    plane.cancel()
    mask.cancel()

    var fast = PixelSymmetry(brush,Mirror.OFF,0,0,jitter=opts)
    plane.begin()
    fast.draw(plane,32,32)
    var failed = False
    try:
        fast.draw(plane,6000,32)
    except:
        failed = True
    assert failed and not plane.payload_bytes()


def main() raises:
    settings()
    packets()
    spray()
    guides()
    print("Brush jitter passed bounds, packets, pressure, mirror, history, held spray, mask, guide and limits")
