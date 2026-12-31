"""Compare bounded RGBA export on five deterministic pixel layers."""
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, TileBounds, TILE_BYTES, TILE_SIDE
from moxi.png_writer import PngWriter


comptime WIDTH = 2048
comptime HEIGHT = 512
comptime SOLID = 0
comptime RAMP = 1
comptime STRIPES = 2
comptime DIAGONAL = 3
comptime NOISE = 4


def measure(kind: Int, name: String) raises:
    var plane = PixelPlane(WIDTH,HEIGHT,1024*TILE_BYTES)
    plane.begin()
    var pixels = List[UInt32](length=TILE_SIDE,fill=0)
    var state = UInt32(1)
    for y in range(HEIGHT):
        if kind == STRIPES:
            state = 1
        for x in range(0,WIDTH,TILE_SIDE):
            for i in range(TILE_SIDE):
                state = state*1664525+1013904223
                var color = UInt32(0x472B61FF)
                if kind == RAMP:
                    color = UInt32((x+i)//8)*0x01010100 | 255
                elif kind == STRIPES or kind == NOISE:
                    color = state | 1
                elif kind == DIAGONAL:
                    color = UInt32((x+i+y)%256)*0x01010100 | 255
                pixels[i] = color
            plane.put_run(x,y,pixels,TILE_SIDE)
    if not plane.commit():
        raise Error("Expected a nonempty benchmark layer")
    var start = perf_counter_ns()
    var writer = PngWriter(plane,TileBounds(0,0,WIDTH,HEIGHT))
    var size = 0
    var calls = 0
    var done = False
    while not done:
        done = writer.advance(plane)
        size += len(writer.output)
        calls += 1
    var elapsed = perf_counter_ns()-start
    print(name,size,calls,elapsed)


def main() raises:
    measure(SOLID,"solid")
    measure(RAMP,"ramp")
    measure(STRIPES,"stripes")
    measure(DIAGONAL,"diagonal")
    measure(NOISE,"noise")
