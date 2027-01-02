"""A zoomed adjustment should show the current view before background tiles."""
from moxi.pixel_tiles import PixelPlane, TILE_SIDE, TILE_BYTES
from moxi.pixel_adjustment import PixelAdjustment, NEGATIVE, COLORIZE, EQUALIZE, BLUR, SHARPEN
from moxi.pixel_marquee import PixelMarquee
from moxi_vector.studio import PixelOrigin
from moxi_vector.visibility import InkBounds
import compare_tools as compare
import level_tools
from moxi.pixel_levels import LevelPoint
import navigation as nav
from pixel_tools import PixelJob, MAX_BATCHES, ADJUST_TILES, OFFSCREEN_BATCHES


comptime TILES = 512
comptime WIDTH = TILES*TILE_SIDE
comptime COLOR = UInt32(0x193045FF)
comptime INVERTED = UInt32(0xE6CFBAFF)
comptime NO_DEADLINE = 1 << 62


def divider():
    var view = compare.Comparison()
    view.point(1,nav.PEN,300,100,400,True,False,False)
    assert not view.dragging()
    assert view.change(compare.SPLIT,0)
    view.point(1,nav.PEN,323,100,400,True,False,False)
    assert not view.dragging()
    view.point(1,nav.PEN,280,100,400,True,False,False)
    assert view.dragging() and view.position == 0.5
    view.point(1,nav.MOUSE,190,100,400,False,False,True)
    view.point(2,nav.PEN,450,100,400,False,True,False)
    assert view.dragging() and view.position == 0.5
    view.point(1,nav.PEN,900,100,400,False,False,False)
    assert view.position == 1
    view.point(1,nav.PEN,190,100,400,False,True,False)
    assert not view.dragging() and view.position == 0.25
    view.point(1,nav.TOUCH,210,100,400,True,False,False)
    view.point(1,nav.TOUCH,0,100,400,False,False,False)
    assert view.position == 0
    view.point(1,nav.MOUSE,0,100,400,False,False,True)
    assert not view.dragging() and view.position == 0.25
    view.point(1,nav.MOUSE,210,100,400,True,False,False)
    assert view.change(compare.POSITION,0.75)
    view.point(1,nav.MOUSE,0,100,400,False,True,False)
    assert not view.dragging() and view.position == 0.75


def directions():
    var view = compare.Comparison()
    assert not view.view().active()
    assert view.change(compare.SPLIT,0)
    var box = InkBounds(-100,200,300,280)
    var normal = view.view()
    assert normal.region(box,False) == InkBounds(-100,200,100,280)
    assert normal.region(box,True,Float32(0.75)) == InkBounds(100,200,200,280)
    assert normal.region(box,False,Float32(0.75)).is_empty()
    assert normal.region(box,False,Float32(0)) == InkBounds(-100,200,100,280)
    assert not normal.must_rebuild(compare.SplitView.full(),False)
    assert compare.SplitView.full().must_rebuild(normal,False)
    view.point(1,nav.TOUCH,100,-100,400,True,False,False)
    assert view.change(compare.TURN,0)
    assert not view.dragging()
    var turned = view.view()
    assert turned.must_rebuild(normal,False)
    assert turned.region(box,True) == InkBounds(-100,240,300,280)
    assert turned.region(box,False,Float32(0.25)) == InkBounds(-100,220,300,240)
    assert turned.region(box,True,Float32(0.25)).is_empty()
    assert turned.region(box,False,Float32(0.25),3) == InkBounds(-100,217,300,240)
    assert turned.region(box,False,Float32(0.5)).is_empty()
    assert turned.region(box,True,Float32(0.5)).is_empty()
    assert view.change(compare.SWAP,0)
    assert view.view().must_rebuild(turned,False)
    assert view.view().must_rebuild(view.view(),True)
    assert not view.view().must_rebuild(view.view(),False)
    assert view.change(compare.SPLIT,0)
    assert view.view() == compare.SplitView.full()


def picking():
    var curve = level_tools.TonePicker(0)
    assert curve.curve_channel.value() == 0
    assert not curve.released(4,nav.PEN,True,True,False,False)
    curve.choose(level_tools.CHANNEL+2)
    assert curve.curve_channel.value() == 2
    assert not curve.released(4,nav.PEN,True,False,True,False)
    var picker = level_tools.TonePicker()
    assert picker.mode == LevelPoint.BLACK
    assert not picker.released(1,nav.PEN,False,True,False,False)
    assert not picker.released(1,nav.PEN,True,False,True,False)
    assert not picker.released(1,nav.PEN,True,True,False,False)
    assert not picker.released(1,nav.TOUCH,True,True,False,False)
    assert not picker.released(1,nav.MOUSE,True,False,False,True)
    assert not picker.released(1,nav.TOUCH,True,False,True,False)
    assert not picker.released(2,nav.PEN,True,False,True,False)
    assert picker.released(1,nav.PEN,True,False,True,False)
    assert not picker.released(1,nav.PEN,True,False,True,False)
    assert not picker.released(2,nav.TOUCH,True,True,False,False)
    assert not picker.released(2,nav.MOUSE,False,False,False,True)
    assert not picker.released(2,nav.TOUCH,True,False,True,False)
    assert not picker.released(3,nav.MOUSE,True,True,False,False)
    picker.choose(level_tools.POINT+2)
    assert picker.mode == LevelPoint.WHITE
    assert not picker.released(3,nav.MOUSE,True,False,True,False)
    assert not picker.released(3,nav.MOUSE,True,True,False,False)
    assert not picker.released(3,nav.MOUSE,False,False,True,False)
    assert picker.released(4,nav.TOUCH,True,True,True,False)
    print("Passed Levels contact ownership, outside releases, cancellation and reselection")


def filters(gaussian: Bool, sharpen: Bool) raises:
    # Each gap can receive blur from both sides. Keep a partial end tile,
    # then force the view to move before the first batch has drained.
    var width = TILE_SIDE*18+3
    var plane = PixelPlane(width,3,38*TILE_BYTES)
    plane.begin()
    for i in range(0,19,2):
        var x = i*TILE_SIDE
        plane.put(x,0,0x802080FF)
        plane.put(x+1,0,0x30FFE0FF)
        plane.put(min(width-1,x+TILE_SIDE-1),1,0x4F394280)
    plane.install_initial()
    var kind = SHARPEN if sharpen else BLUR
    var amount = 100 if sharpen else 4
    plane.begin()
    var original = PixelAdjustment(plane,kind,amount,gaussian=gaussian)
    assert original.advance(plane,128)
    var expected = List[UInt32]()
    for y in range(3):
        for x in range(width):
            expected.append(plane.sample(x,y))
    plane.cancel()
    plane.begin()
    var edit = PixelAdjustment(plane,kind,amount,gaussian=gaussian)
    var last = Float64(width-3)
    edit.prioritize(plane,last-0.125,0,last+3,1,False)
    assert not edit.advance(plane,2)
    assert plane.sample(width-3,0) == expected[width-3] and expected[width-3] != 0x802080FF
    if not sharpen:
        assert plane.sample(width-4,0) == expected[width-4] and expected[width-4] != 0
    assert plane.sample(0,0) == 0x802080FF
    # Enqueue several neighbors, pan to a different one with a single
    # remaining unit of work, then pan back to an already completed tile.
    edit.prioritize(plane,2*TILE_SIDE,0,9*TILE_SIDE,1,True)
    assert not edit.advance(plane,1)
    var target = (10 if sharpen else 9)*TILE_SIDE
    edit.prioritize(plane,Float64(target),0,Float64(target)+0.125,0.5,True)
    assert not edit.advance(plane,1)
    assert plane.sample(target,0) == expected[target]
    assert expected[target] != plane.sample(target,0,False)
    edit.prioritize(plane,last,0,last+3,3,True)
    var steps = 0
    while not edit.advance(plane,1):
        edit.prioritize(plane,last,0,last+3,3,False)
        steps += 1
        assert steps < 40 and not edit.finished_filter(plane)
    assert edit.finished_filter(plane)
    for y in range(3):
        for x in range(width):
            assert plane.sample(x,y) == expected[y*width+x]
    plane.cancel()
    assert plane.sample(0,0) == 0x802080FF and plane.sample(width-4,0) == 0


def main() raises:
    filters(False,False)
    filters(True,False)
    filters(False,True)
    filters(True,True)
    print("Passed visible blur spread, Gaussian and sharpen priority, mid-batch pan and exact final pixels")
    picking()
    divider()
    directions()
    var plane = PixelPlane(WIDTH,1,2*TILES*TILE_BYTES)
    plane.begin()
    for i in range(TILES):
        plane.put(i*TILE_SIDE,0,COLOR)
    plane.install_initial()
    var origin = PixelOrigin(-8192,400)
    var x = Float64(WIDTH+origin.x)
    var right = InkBounds(x-TILE_SIDE-0.125,400.75,x,401)
    var left = InkBounds(-8192,400,-8192+2*TILE_SIDE,401)
    var all_tiles = InkBounds.uncullable()
    var job = PixelJob()
    plane.begin()
    job.effect = PixelAdjustment(plane,NEGATIVE,100)
    # An expired deadline still makes progress. A fractional sliver counts.
    job.advance_effect(plane,origin,right,0)
    assert not job.ready and plane.pending_count() == ADJUST_TILES
    assert plane.sample(WIDTH-TILE_SIDE,0) == INVERTED
    assert plane.sample(WIDTH-2*TILE_SIDE,0) == INVERTED
    assert plane.sample(0,0) == COLOR
    job.advance_effect(plane,origin,left,0)
    assert plane.pending_count() == 2*ADJUST_TILES
    assert plane.sample(0,0) == INVERTED and plane.sample(TILE_SIDE,0) == INVERTED
    job.advance_effect(plane,origin,left,NO_DEADLINE)
    assert not job.ready and plane.pending_count() == (2+OFFSCREEN_BATCHES)*ADJUST_TILES
    job.advance_effect(plane,origin,all_tiles,NO_DEADLINE)
    assert plane.pending_count() == (2+OFFSCREEN_BATCHES+MAX_BATCHES)*ADJUST_TILES
    while not job.ready:
        job.advance_effect(plane,origin,all_tiles,NO_DEADLINE)
    assert plane.pending_count() == TILES
    for i in range(TILES):
        assert plane.sample(i*TILE_SIDE,0) == INVERTED
    assert plane.commit()
    assert plane.undo() and plane.sample(WIDTH-TILE_SIDE,0) == COLOR
    assert plane.redo() and plane.sample(0,0) == INVERTED
    assert plane.undo()
    plane.discard_redo()

    # Same viewport and new effect must restart from visible tiles.
    job.ready = False
    plane.begin()
    job.effect = PixelAdjustment(plane,COLORIZE,0)
    job.advance_effect(plane,origin,right,NO_DEADLINE)
    assert plane.pending_count() == OFFSCREEN_BATCHES*ADJUST_TILES
    assert plane.sample(WIDTH-TILE_SIDE,0) != COLOR
    plane.cancel()
    plane.begin(selection=PixelMarquee(0,0,WIDTH,1,False,False))
    job.effect = PixelAdjustment(plane,NEGATIVE,100)
    job.advance_effect(plane,origin,right,NO_DEADLINE)
    assert plane.pending_count() == MAX_BATCHES*ADJUST_TILES
    assert plane.sample(WIDTH-TILE_SIDE,0) == INVERTED
    plane.cancel()
    assert plane.sample(WIDTH-TILE_SIDE,0) == COLOR
    # A global histogram must cover both the visible dark pixel and all
    # brighter offscreen pixels before the first write reaches the viewport.
    var tones = PixelPlane(WIDTH,1,2*TILES*TILE_BYTES)
    tones.begin()
    for i in range(TILES):
        tones.put(i*TILE_SIDE,0,UInt32(0x303030FF if i == TILES-1 else 0x909090FF))
    tones.install_initial()
    tones.begin()
    job.effect = PixelAdjustment(tones,EQUALIZE,100)
    for _ in range(TILES//ADJUST_TILES):
        job.advance_effect(tones,origin,right,0)
    assert not job.ready and not tones.pending_count()
    job.advance_effect(tones,origin,right,0)
    assert tones.sample(WIDTH-TILE_SIDE,0) == 0x000000FF
    assert tones.sample(WIDTH-2*TILE_SIDE,0) == 0xFFFFFFFF
    assert tones.sample(0,0) == 0x909090FF
    tones.cancel()
    # Pan late in collection. The callback that finishes the histogram
    # can start writing immediately, with a fresh ordering for the new view.
    tones.begin()
    job.ready = False
    job.effect = PixelAdjustment(tones,EQUALIZE,100)
    for _ in range(TILES//ADJUST_TILES-1):
        job.advance_effect(tones,origin,left,0)
    job.advance_effect(tones,origin,right,NO_DEADLINE)
    assert not job.ready
    assert tones.sample(WIDTH-TILE_SIDE,0) == 0x000000FF
    assert tones.sample(WIDTH-2*TILE_SIDE,0) == 0xFFFFFFFF
    tones.cancel()
    print("Passed fractional focus, panning, deadlines, lookup caps, selection, cancellation and history")
