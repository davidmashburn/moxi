"""Centered selection outlines, holes and sparse pages without new layers."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_channel import PixelChannel, LIMIT
from moxi.pixel_marquee import PixelMarquee, SUBTRACT
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.guide_stroke import GuideStroke, GuideBrush
from moxi_vector.pixel_guide import PixelGuide
from moxi_vector.selection_trace import SelectionTrace


def finish(mut stroke: GuideStroke, mut plane: PixelPlane) raises:
    assert stroke.selection
    while not stroke.advance(plane):
        pass
    assert stroke.advance(plane)


def hole() raises:
    var outer = PixelMarquee(26,12,124,92,False,False)
    var region = outer.combined(PixelMarquee(54,36,96,74,False,False),SUBTRACT)
    var plane = PixelPlane(128,128,32*TILE_BYTES)
    var ink = PixelBrush.start(8,0x123456FF,pencil=True)
    var stroke = GuideStroke(SelectionTrace(region,160,100),GuideBrush(ink,10,-2))
    plane.begin()
    assert not stroke.advance(plane) and not plane.payload_bytes()
    var original = ink.color
    ink.color = 255
    ink.diameter = 50
    finish(stroke,plane)
    ink.color = original
    for x in [16,44,86,114]:
        assert plane.sample(x-2,60) == ink.color and plane.sample(x+2,60) == ink.color
        assert not plane.sample(x-6,60) and not plane.sample(x+6,60)
    assert not plane.sample(30,26) and not plane.sample(70,60)
    assert region.coverage(55,58) == 0 and region.coverage(53,58) == 255
    assert not plane.sample(17,60,False) and plane.commit()
    assert plane.undo() and not plane.tile_count()
    assert plane.redo() and plane.sample(17,60) == ink.color
    stroke = GuideStroke(SelectionTrace(region,160,100),GuideBrush(PixelBrush.start(20,255),10,-2))
    plane.begin(alpha_locked=True)
    finish(stroke,plane)
    assert plane.sample(17,60) == 255 and not plane.sample(22,60)
    plane.cancel()
    assert plane.sample(17,60) == ink.color


def sparse() raises:
    var data = PixelChannel(LIMIT,LIMIT,False)
    data.add(64,77,UInt64(1)<<19)
    data.add(LIMIT-64,LIMIT-2,UInt64(1)<<60)
    var region = PixelMarquee.from_channel(data^,0,0)
    var stroke = GuideStroke(SelectionTrace(region,LIMIT,LIMIT),GuideBrush(PixelBrush.start(4,255)))
    var plane = PixelPlane(LIMIT,LIMIT,32*TILE_BYTES)
    plane.begin()
    finish(stroke,plane)
    assert plane.sample(83,77) != 0 and plane.sample(LIMIT-4,LIMIT-2) != 0
    assert not plane.sample(LIMIT//2,LIMIT//2)
    assert plane.commit() and plane.tile_count() == 2

    # Many tiny independent rings can exceed the curve budget. Each costs five grid points.
    var dots = PixelChannel(2048,64,False)
    for i in range(16):
        dots.add(64*i,4,0x5555555555555555)
    var row = PixelMarquee.from_channel(dots^,0,0)
    var trace = SelectionTrace(row,2048,64)
    while not trace.advance(16):
        pass
    var guide = PixelGuide(trace^)
    assert guide.count() == 5*512 and guide.length == 4*512


def refused() raises:
    var plane = PixelPlane(64,64,8*TILE_BYTES)
    for outside in [True,False]:
        var side = Float64(LIMIT)
        var start = side if outside else 0.0
        var region = PixelMarquee(start,start,start+side,start+side,False,False)
        var stroke = GuideStroke(SelectionTrace(region,LIMIT,LIMIT),GuideBrush(PixelBrush.start(4,255)))
        plane.begin()
        for _ in range(2):
            var failed = False
            try:
                finish(stroke,plane)
            except:
                failed = True
            assert failed and not plane.payload_bytes()


def interrupted() raises:
    var region = PixelMarquee(16,16,210,32,False,False)
    var ink = GuideBrush(PixelBrush.start(3,255,pencil=True),budget=64)
    var stroke = GuideStroke(SelectionTrace(region,256,64),ink^)
    var plane = PixelPlane(256,64,16*TILE_BYTES)
    plane.begin()
    while not plane.sample(16,16):
        if stroke.advance(plane):
            raise Error("Expected a partial preview")
    var failed = False
    try:
        finish(stroke,plane)
    except:
        failed = True
    assert failed and not plane.payload_bytes() and not plane.sample(16,16)


def main() raises:
    hole()
    sparse()
    refused()
    interrupted()
    print("Centered outlines, holes, offsets, sparse islands, alpha lock, history and limits passed")
