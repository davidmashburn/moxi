"""Check that repeated bitmap projections preserve colors and bounded storage."""
from moxi.pixel_overview_cache import OverviewCache, OverviewOutput, OVERVIEW_BYTES, OVERVIEW_TILES
from moxi.pixel_tiles import PROJECTION_CHANGES, PixelPlane, TileBounds, TILE_BYTES, TILE_SIDE
from moxi.pixel_mask_paint import MaskPaint
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_effects import PixelEffect, PixelEffects, LayerEffects, NEGATIVE


@fieldwise_init
struct Probe(OverviewOutput):
    var calls: Int
    var first: UInt32
    var last: Int

    def bitmap(mut self, bounds: TileBounds, data: List[UInt8], side: Int):
        assert len(data) == 4*side*side
        self.calls += 1
        self.last = bounds.x
        self.first = 0
        for i in range(4):
            self.first = (self.first << 8) | UInt32(data[i])


def check(mut view: OverviewCache[Probe], mut plane: PixelPlane,
          expected: UInt32, hit: Bool, scale: Float32 = 0.25) raises:
    view.set_target(Probe(0,0,-1))
    assert view.draw(plane,scale,0,0,64,64)
    assert view.hits() == Int(hit) and view.misses() == Int(not hit)
    ref output = view._visit.target
    assert output.calls == 1 and output.last == 0 and output.first == expected


def revisions() raises:
    var plane = PixelPlane(67,64,TILE_BYTES*8)
    var initial = UInt32(0x214263FF)
    var next = UInt32(0x9A631BFF)
    plane.begin()
    for i in range(16):
        plane.put(i%4,i//4,initial)
    assert plane.commit()
    var view = OverviewCache[Probe](Probe(0,0,-1))
    check(view,plane,initial,False)
    check(view,plane,initial,True,0.13)
    assert not view.draw(plane,1,0,0,64,64)
    assert view._visit.target.calls == 1
    plane.begin()
    plane.put(0,0,next)
    assert not view.draw(plane,0.25,0,0,64,64)
    assert view._visit.target.calls == 1
    plane.cancel()
    check(view,plane,initial,True)
    plane.begin()
    for i in range(16):
        plane.put(i%4,i//4,next)
    assert plane.commit()
    check(view,plane,next,False)
    assert plane.undo()
    check(view,plane,initial,False)
    assert plane.redo()
    check(view,plane,next,False)
    check(view,plane,next,False,0.125)
    check(view,plane,next,True,0.125)
    var copy = plane.duplicate(TILE_BYTES*8)
    check(view,copy,next,False,0.125)
    var stack = PixelEffects()
    stack.append(PixelEffect(NEGATIVE,100))
    copy.install_effects(LayerEffects(stack))
    check(view,copy,0x659CE4FF,False,0.125)
    check(view,copy,0x659CE4FF,True,0.125)
    var mask = PixelChannel(67,64,False)
    mask.add(0,0,15)
    copy.install_mask(LayerMask(ChannelRef(mask^)))
    check(view,copy,0x659CE440,False,0.125)
    check(view,copy,0x659CE440,True,0.125)
    copy.install_mask(LayerMask())
    check(view,copy,0x659CE4FF,False,0.125)
    check(view,plane,next,False,0.125)


def draw_three(mut view: OverviewCache[Probe], mut plane: PixelPlane, hits: Int, tiles: Int = 3) raises:
    view.set_target(Probe(0,0,-1))
    assert view.draw(plane,0.25,0,0,192,64)
    assert view.hits() == hits and view.misses() == tiles-hits
    assert view._visit.target.calls == tiles
    assert len(view._visit.index) == tiles and len(view._visit.cells) == tiles
    for i in range(tiles):
        assert view._visit.index[view._visit.cells[i].key] == i


def small_edits() raises:
    var plane = PixelPlane(192,1,TILE_BYTES*16)
    plane.begin()
    for i in range(3):
        plane.put(i*TILE_SIDE,0,0x123456FF)
    assert plane.commit()
    var fast = OverviewCache[Probe](Probe(0,0,-1))
    var slow = OverviewCache[Probe](Probe(0,0,-1))
    draw_three(fast,plane,0)
    draw_three(slow,plane,0)
    plane.begin()
    plane.put(0,0,0xABCDEF80)
    assert plane.commit()
    # Let the host consume its independent damage before reducing tiles.
    plane.presented()
    draw_three(fast,plane,2)
    check(fast,plane,0xABCDEF20,True)
    assert plane.undo()
    draw_three(fast,plane,2)
    check(fast,plane,0x12345640,True)
    assert plane.redo()
    draw_three(fast,plane,2)
    # A second view catches up after three changes to the same key.
    draw_three(slow,plane,2)
    check(slow,plane,0xABCDEF20,True)
    plane.begin()
    plane.put(TILE_SIDE,0,0)
    assert plane.commit()
    draw_three(fast,plane,2,2)
    assert plane.undo()
    draw_three(fast,plane,2)
    assert plane.redo()
    # Catch up offscreen, then branch after undo to replace the middle.
    check(slow,plane,0xABCDEF20,True)
    draw_three(slow,plane,2,2)
    assert plane.undo()
    plane.begin()
    plane.put(TILE_SIDE,0,0x4488CCFF)
    assert plane.commit()
    draw_three(slow,plane,2)
    assert slow.draw(plane,0.25,64,0,128,1)
    assert slow._visit.target.first == 0x4488CC40 and slow.hits() == 1
    draw_three(fast,plane,2)
    # Exactly one ring is recoverable even after wrapping. One more
    # invalidates only the view that fell behind.
    for count in [PROJECTION_CHANGES,PROJECTION_CHANGES+1]:
        for _ in range(count):
            if plane.can_redo():
                assert plane.redo()
            else:
                assert plane.undo()
            draw_three(fast,plane,2)
        draw_three(slow,plane,2 if count == PROJECTION_CHANGES else 0)
        draw_three(slow,plane,3)
    assert len(plane._projection.value()[].keys) == PROJECTION_CHANGES

    plane.install_mask(LayerMask(ChannelRef(PixelChannel(192,1,True))))
    draw_three(fast,plane,0)
    var stroke = PixelChannel(192,1,False)
    stroke.add(0,0,1)
    var paint = MaskPaint(plane.mask,ChannelRef(stroke^),False,4096)
    while not paint.advance(1):
        pass
    var delta = paint^.finish(plane.mask)
    plane._exchange_paint(delta)
    draw_three(fast,plane,2)
    check(fast,plane,0,True)
    plane._exchange_paint(delta)
    draw_three(fast,plane,2)
    check(fast,plane,0xABCDEF20,True)
    var effects = PixelEffects()
    effects.append(PixelEffect(NEGATIVE,100))
    plane.install_effects(LayerEffects(effects))
    draw_three(fast,plane,0)
    check(fast,plane,0x54321020,True)


struct Indexed(OverviewOutput):
    var calls: Int

    def __init__(out self):
        self.calls = 0

    def bitmap(mut self, bounds: TileBounds, data: List[UInt8], side: Int):
        var i = bounds.x//TILE_SIDE
        assert data[0] == UInt8(i>>8) and data[1] == UInt8(i&255)
        assert data[2] == 0 and Int(data[3]) == (64 if side == 32 else 16)
        self.calls += 1


def pressure() raises:
    var plane = PixelPlane(640*TILE_SIDE,1,641*TILE_BYTES)
    plane.begin()
    for i in range(640):
        plane.put(i*TILE_SIDE,0,(UInt32(i)<<16)|0xFF)
    assert plane.commit()
    var view = OverviewCache[Indexed](Indexed())
    for frame in range(4):
        view.set_target(Indexed())
        assert view.draw(plane,0.25,0,0,640*TILE_SIDE,1)
        assert view.payload_bytes() == OVERVIEW_BYTES
        assert view.hits() == (0 if frame == 0 else 256)
        assert view.misses()+view.hits() == 640
        assert view._visit.target.calls == 640
    # A disjoint viewport eventually replaces the protected working set.
    for frame in range(3):
        view.set_target(Indexed())
        assert view.draw(plane,0.25,320*TILE_SIDE,0,576*TILE_SIDE,1)
        assert view._visit.target.calls == 256
        assert view.payload_bytes() == OVERVIEW_BYTES
        if frame == 2:
            assert view.hits() == 256 and view.misses() == 0
    assert view.draw(plane,0.125,0,0,640*TILE_SIDE,1)
    assert view.payload_bytes() == 640*16*16*4
    assert view.draw(plane,0.125,0,0,640*TILE_SIDE,1)
    assert view.hits() == 640
    plane.begin()
    plane.put(0,0,0xD21478FF)
    view.release()
    assert not view.payload_bytes() and not view._projection
    assert not len(view._visit.index) and not len(view._visit.image.data)
    assert not view.draw(plane,0.125,0,0,640*TILE_SIDE,1)
    assert plane.commit()
    assert plane.undo()
    view.release()
    assert view.draw(plane,0.125,0,0,640*TILE_SIDE,1)
    assert view.misses() == 640 and not view.hits()
    assert view.draw(plane,0.125,0,0,640*TILE_SIDE,1)
    assert view.hits() == 640
    # Synthetic coordinates exercise the entry bound without allocating
    # thousands of full source tiles or undo records.
    var tiny = OverviewCache[Probe](Probe(0,0,-1))
    assert tiny.draw(plane,0.001,0,0,0,0)
    var data = List[UInt8](length=TILE_BYTES,fill=0)
    for i in range(OVERVIEW_TILES+32):
        var x = i*TILE_SIDE
        tiny._visit.tile(TileBounds(x,0,x+TILE_SIDE,1),data)
    assert tiny.payload_bytes() == OVERVIEW_TILES*4
    assert len(tiny._visit.index) == OVERVIEW_TILES


def main() raises:
    revisions()
    small_edits()
    pressure()
    print("Passed bitmap overview reuse, committed revisions, edits, levels, masks, effects, eviction and memory pressure")
