"""Compare bounded RGBA export on six deterministic pixel layers."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, TileBounds, TILE_BYTES, TILE_SIDE
from moxi.png_writer import PngWriter


comptime SOLID = 0
comptime RAMP = 1
comptime STRIPES = 2
comptime DIAGONAL = 3
comptime NOISE = 4
comptime ALTERNATE = 5


def measure[width: Int, height: Int](kind: Int, name: String) raises:
    var plane = PixelPlane(width,height,1024*TILE_BYTES)
    plane.begin()
    var pixels = List[UInt32](length=TILE_SIDE,fill=0)
    var state = UInt32(1)
    for y in range(height):
        if kind == STRIPES:
            state = 1
        for x in range(0,width,TILE_SIDE):
            for i in range(TILE_SIDE):
                state = state*1664525+1013904223
                var color = UInt32(0x472B61FF)
                if kind == RAMP:
                    color = UInt32(((x+i)//8)%256)*0x01010100 | 255
                elif kind == STRIPES or kind == NOISE or (kind == ALTERNATE and y%2 == 0):
                    color = state | 1
                elif kind == DIAGONAL:
                    color = UInt32((x+i+y)%256)*0x01010100 | 255
                pixels[i] = color
            plane.put_run(x,y,pixels,TILE_SIDE)
    if not plane.commit():
        raise Error("Expected a nonempty benchmark layer")
    var start = perf_counter_ns()
    var writer = PngWriter(plane,TileBounds(0,0,width,height))
    var size = 0
    var calls = 0
    var done = False
    while not done:
        done = writer.advance(plane)
        size += len(writer.output)
        calls += 1
    var elapsed = perf_counter_ns()-start
    print(name,size,calls,elapsed)


def suite[width: Int, height: Int]() raises:
    measure[width,height](SOLID,"solid")
    measure[width,height](RAMP,"ramp")
    measure[width,height](STRIPES,"stripes")
    measure[width,height](DIAGONAL,"diagonal")
    measure[width,height](NOISE,"noise")
    measure[width,height](ALTERNATE,"alternating")


def main() raises:
    var args = argv()
    if len(args) > 1 and args[1] == "--wide":
        suite[16384,64]()
    else:
        suite[2048,512]()
