"""Cost of a full low-zoom redraw after a small or broad bitmap edit."""
from std.time import perf_counter_ns
from moxi.pixel_overview import TileOverview
from moxi.pixel_overview_cache import OverviewCache, OVERVIEW_BYTES
from moxi.pixel_tiles import PROJECTION_CHANGES, PixelPlane, TILE_SIDE
from pixel_overview_bench import Digest, Direct, VISIBLE, TILES, source, adjust


comptime SCALE = Float32(0.125)
comptime EDGE = VISIBLE*TILE_SIDE


def measure_edits(mut plane: PixelPlane, filtered: Bool, changed: Int) raises:
    var view = OverviewCache[Digest](Digest(0,0))
    assert view.draw(plane,SCALE,0,0,EDGE,EDGE)
    var original = view._visit.target.total
    assert view.misses() == TILES
    for trial in range(12):
        # Vary the working set. Paint at x=8 within a covered mask stripe.
        plane.begin()
        for i in range(changed):
            var key = (trial*97+i)%TILES
            plane.put(key%VISIBLE*TILE_SIDE+8,key//VISIBLE*TILE_SIDE,0xE89010FF)
        assert plane.commit()
        for back in range(2):
            if back:
                assert plane.undo()
            var direct = Direct(TileOverview(SCALE),Digest(0,0))
            view.set_target(Digest(0,0))
            var uncached = 0
            var cached = 0
            for k in range(2):
                var start = perf_counter_ns()
                if (trial+k)%2 == 0:
                    plane.visit_tiles(direct,0,0,EDGE,EDGE,False)
                    uncached = Int(perf_counter_ns()-start)
                else:
                    var ok = view.draw(plane,SCALE,0,0,EDGE,EDGE)
                    cached = Int(perf_counter_ns()-start)
                    assert ok
            assert direct.target.count == TILES and view._visit.target.count == TILES
            assert direct.target.total == view._visit.target.total
            assert (direct.target.total == original) == Bool(back)
            assert view.hits()+view.misses() == TILES
            assert view.misses() == (changed if changed <= PROJECTION_CHANGES else TILES)
            assert view.payload_bytes() == OVERVIEW_BYTES
            if trial >= 2:
                print(Int(filtered),changed,trial,back,uncached,cached,view.hits(),direct.target.total)


def main() raises:
    var plane = source()
    print("filtered edited_tiles trial undo direct_ns cache_ns hits checksum")
    for filtered in range(2):
        if filtered:
            adjust(plane)
        for changed in [1,16,256,257]:
            measure_edits(plane,Bool(filtered),changed)
