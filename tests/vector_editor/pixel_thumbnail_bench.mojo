"""Measure thumbnail work in two-unit batches, independent of host frame rate."""
from std.time import perf_counter_ns
import moxi.pixel_transform as turns
from moxi.pixel_tiles import PixelPlane, TILE_SIDE


comptime BUDGET = 64 << 20
comptime SIDE = 2048
comptime BLUE = UInt32(0x204080FF)
comptime RED = UInt32(0xEE3333FF)


def fixture(width: Int) raises -> PixelPlane:
    var plane = PixelPlane(width,width,BUDGET)
    var blue = List[UInt32](length=TILE_SIDE,fill=BLUE)
    var red = List[UInt32](length=TILE_SIDE,fill=RED)
    for top in range(0,SIDE,TILE_SIDE):
        plane.begin()
        for y in range(top,top+TILE_SIDE):
            for x in range(0,SIDE,TILE_SIDE):
                if x < SIDE//2:
                    plane.put_run(x,y,blue,TILE_SIDE)
                else:
                    plane.put_run(x,y,red,TILE_SIDE)
        plane.install_initial()
    return plane^


def measure(source: PixelPlane, side: Int, nearest: Bool) raises:
    var mode = turns.NEAREST if nearest else turns.SMOOTH
    var start = perf_counter_ns()
    var job = turns.PixelTransform(source,mode,BUDGET-source.payload_bytes(),width=side,height=side)
    var calls = 1
    while not job.advance(source,2):
        calls += 1
        if calls > 4096:
            raise Error("Thumbnail did not finish")
    var result = job^.finish()
    var elapsed = perf_counter_ns()-start
    for y in range(side):
        for x in range(side):
            var value = UInt32(0)
            if side == 1:
                value = RED if nearest else UInt32(0x873A5AFF)
            elif x < side*SIDE//source.width and y < side*SIDE//source.width:
                value = BLUE if x < side*SIDE//source.width//2 else RED
            if result.sample(x,y) != value:
                raise Error("Wrong thumbnail pixel")
    print("source",source.width,"tiles",source.tile_count(),"target",side,
          "nearest",nearest,"calls",calls,"ns",elapsed)


def main() raises:
    var dense = fixture(SIDE)
    var quarter = fixture(SIDE*2)
    for mode in range(2):
        measure(dense,1,Bool(mode))
        measure(dense,128,Bool(mode))
        measure(quarter,128,Bool(mode))
