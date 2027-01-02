"""Time preview, publication and warm Undo/Redo on a 4K RGB gradient."""
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, TILE_SIDE
from moxi.pixel_adjustment import PixelAdjustment, NEGATIVE, BRIGHTNESS


comptime WIDTH = 3840
comptime HEIGHT = 2160
comptime BUDGET = 64*1024*1024


def fixture() raises -> PixelPlane:
    var source = PixelPlane(WIDTH,HEIGHT,BUDGET)
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    for top in range(0,HEIGHT,TILE_SIDE):
        source.begin()
        for left in range(0,WIDTH,TILE_SIDE):
            for y in range(top,min(top+TILE_SIDE,HEIGHT)):
                for i in range(TILE_SIDE):
                    var x = i+left
                    row[i] = UInt32((((x+y)&255)<<24) | (((x+2*y)&255)<<16) | (((x-y)&255)<<8) | 255)
                source.put_run(left,y,row,TILE_SIDE)
        source.install_initial()
    return source^


def measure(kind: Int) raises:
    var plane = fixture()
    var initial = plane.payload_bytes()
    var start = perf_counter_ns()
    plane.begin()
    var edit = PixelAdjustment(plane,kind,100 if kind == NEGATIVE else 10)
    while not edit.advance(plane,8):
        pass
    var preview = perf_counter_ns()
    if not plane.commit():
        raise Error("Missing adjustment")
    var finish = perf_counter_ns()
    var extra = plane.payload_bytes()-initial
    comptime pairs = 6
    for _ in range(pairs):
        if not plane.undo() or not plane.redo():
            raise Error("Missing history")
    var cost = (perf_counter_ns()-finish)//pairs
    print("invert",kind == NEGATIVE,"bytes",extra,"preview ns",preview-start,"publish ns",finish-preview,"pair ns",cost)
    if kind == NEGATIVE:
        for y in range(0,HEIGHT,37):
            for x in range(0,WIDTH,31):
                var old = UInt32((((x+y)&255)<<24) | (((x+2*y)&255)<<16) | (((x-y)&255)<<8) | 255)
                assert plane.sample(x,y) == (old ^ 0xFFFFFF00)


def main() raises:
    measure(NEGATIVE)
    measure(BRIGHTNESS)
