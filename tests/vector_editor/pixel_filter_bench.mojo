"""Compare filter cost and output on opaque and translucent layers."""
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, TILE_SIDE
from moxi.pixel_adjustment import PixelAdjustment, BLUR, SHARPEN


comptime WIDTH = 3840
comptime HEIGHT = 2160


def image(opaque: Bool) raises -> PixelPlane:
    var plane = PixelPlane(WIDTH,HEIGHT,64*1024*1024)
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    for top in range(0,HEIGHT,TILE_SIDE):
        plane.begin()
        for left in range(0,WIDTH,TILE_SIDE):
            for y in range(top,min(top+TILE_SIDE,HEIGHT)):
                for i in range(TILE_SIDE):
                    var x = left+i
                    var alpha = 255 if opaque else (x+7*y)&255
                    row[i] = UInt32((((x+y)&255)<<24) | (((x+2*y)&255)<<16) | (((x-y)&255)<<8) | alpha)
                plane.put_run(left,y,row,TILE_SIDE)
        plane.install_initial()
    return plane^


def measure(mut plane: PixelPlane, kind: Int, amount: Int, gaussian: Bool, opaque: Bool) raises:
    var start = perf_counter_ns()
    plane.begin()
    var edit = PixelAdjustment(plane,kind,amount,gaussian=gaussian)
    while not edit.advance(plane,2):
        pass
    var elapsed = Int(perf_counter_ns()-start)
    var digest = UInt64(0)
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    for y in range(HEIGHT):
        for x in range(0,WIDTH,TILE_SIDE):
            _ = plane.preview_run(x,y,TILE_SIDE,row)
            for value in row:
                digest = (digest*16777619) ^ UInt64(value)
    print(opaque,kind,amount,gaussian,elapsed,plane.pending_count(),digest)
    plane.cancel()


def main() raises:
    for i in range(2):
        var opaque = i == 0
        var plane = image(opaque)
        measure(plane,BLUR,4,False,opaque)
        measure(plane,SHARPEN,100,False,opaque)
        measure(plane,BLUR,4,True,opaque)
        measure(plane,BLUR,16,True,opaque)
