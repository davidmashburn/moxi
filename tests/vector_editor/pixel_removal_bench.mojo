"""Measure preview and forced patch encoding on neutral and colored 4K input.

Run with mojo run -D ASSERT=all -I src tests/vector_editor/pixel_removal_bench.mojo
Whole-layer removal actually saves an eight-byte command. Force the pixel
patch fallback for comparison, excluding its seven-byte header and allowing
results larger than the normal 16 MiB limit.
"""
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, TILE_SIDE, TILE_BYTES
from moxi.pixel_adjustment import PixelAdjustment, COLOR_TO_ALPHA
from moxi.pixel_color_to_alpha import ColorToAlpha
from moxi_vector.pixel_runs import write_tile


comptime WIDTH = 3840
comptime HEIGHT = 2160
comptime BUDGET = 2*(WIDTH//TILE_SIDE)*((HEIGHT+TILE_SIDE-1)//TILE_SIDE)*TILE_BYTES
comptime STREAM_LIMIT = 64*1024*1024


def fixture(gray: Bool) raises -> PixelPlane:
    var source = PixelPlane(WIDTH,HEIGHT,BUDGET)
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    for top in range(0,HEIGHT,TILE_SIDE):
        source.begin()
        for left in range(0,WIDTH,TILE_SIDE):
            for y in range(top,min(top+TILE_SIDE,HEIGHT)):
                for i in range(TILE_SIDE):
                    var x = i+left
                    var r = (x+y) & 255
                    var g = r if gray else (x+2*y) & 255
                    var b = r if gray else (x-y) & 255
                    row[i] = UInt32((r << 24) | (g << 16) | (b << 8) | 255)
                source.put_run(left,y,row,TILE_SIDE)
        source.install_initial()
    return source^


def measure(gray: Bool) raises:
    var source = fixture(gray)
    for trial in range(7):
        var start = perf_counter_ns()
        source.begin()
        var edit = PixelAdjustment(source,COLOR_TO_ALPHA,0)
        while not edit.advance(source,8):
            pass
        var middle = perf_counter_ns()
        assert Bool(edit.finished_removal(source))
        var patch = List[UInt8]()
        var colors = List[UInt32](length=TILE_SIDE,fill=0)
        for i in range(source.pending_count()):
            if not write_tile(source,i,patch,colors,STREAM_LIMIT,recovery=True,repeat_rows=True):
                raise Error("Empty patch tile")
        var end = perf_counter_ns()
        print("gray",gray,"trial",trial,"preview ns",middle-start,"forced patch ns",end-middle,"bytes",len(patch))
        for y in range(0,HEIGHT,47):
            for x in range(0,WIDTH,31):
                var before = source.sample(x,y,False)
                assert source.sample(x,y) == ColorToAlpha().apply(before,255)
        source.cancel()


def main() raises:
    measure(True)
    measure(False)
