"""Measure recoloring a 4K image in eight-tile preview batches."""
from std.time import perf_counter_ns
from moxi.pixel_adjustment import PixelAdjustment, GRADIENT_MAP, COLORIZE
from moxi.pixel_tiles import PixelPlane
from pixel_invert_bench import fixture, WIDTH, HEIGHT


def measure(mut plane: PixelPlane, kind: Int, fade: Bool) raises:
    var colors = List[UInt32]()
    if kind == GRADIENT_MAP:
        for i in range(256):
            colors.append((UInt32(255-i) << 24) | (UInt32(i) << 16)
                          | 0x4700 | UInt32(i if fade else 255))
    var initial = plane.payload_bytes()
    var start = perf_counter_ns()
    plane.begin()
    var edit = PixelAdjustment(plane,kind,0,ramp=colors)
    while not edit.advance(plane,8):
        pass
    var duration = perf_counter_ns()-start
    var checksum = UInt32(0)
    for y in range(0,HEIGHT,37):
        for x in range(0,WIDTH,31):
            checksum ^= plane.sample(x,y)
    print("colorize" if kind == COLORIZE else "fade" if fade else "map",
          "ns",duration,"bytes",plane.payload_bytes()-initial,"check",checksum)
    plane.cancel()


def main() raises:
    var plane = fixture()
    measure(plane,GRADIENT_MAP,False)
    measure(plane,GRADIENT_MAP,True)
    measure(plane,COLORIZE,False)
