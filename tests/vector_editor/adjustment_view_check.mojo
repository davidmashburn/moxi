"""A zoomed adjustment should show the current view before background tiles."""
from moxi.pixel_tiles import PixelPlane, TILE_SIDE, TILE_BYTES
from moxi.pixel_adjustment import PixelAdjustment, NEGATIVE, COLORIZE, EQUALIZE
from moxi.pixel_marquee import PixelMarquee
from moxi_vector.studio import PixelOrigin
from moxi_vector.visibility import InkBounds
import compare_tools as compare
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


def main() raises:
    divider()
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
