"""Measure one 1024-square bitmap gradient preview on a blank layer."""
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi.pixel_gradient import GradientRamp, PixelGradient, GradientStop
from moxi.pixel_gradient import LINEAR, BILINEAR, RADIAL, HSV_CW, REFLECT, SINE


def trial(label: String, ramp: GradientRamp) raises:
    var plane = PixelPlane(1024,1024,512*TILE_BYTES)
    for i in range(2):
        plane.begin()
        var start = perf_counter_ns()
        var job = PixelGradient(plane,ramp)
        while not job.advance(plane,32):
            pass
        var elapsed = perf_counter_ns()-start
        var digest = UInt64(0)
        for y in range(0,1024,31):
            for x in range(0,1024,23):
                var color = plane.sample(x,y)
                assert color == ramp.sample(x,y)
                digest += UInt64(color)
        if i:
            print(label,plane.pending_count(),digest,elapsed)
        plane.cancel()


def main() raises:
    var first = UInt32(0xEE0022FF)
    var last = UInt32(0x3344CCFF)
    var stops: List[GradientStop] = [GradientStop(33,0x00805580),GradientStop(60,0xEEEE22FF)]
    trial("horizontal",GradientRamp(0,0,1024,0,first,last))
    trial("vertical",GradientRamp(0,0,0,1024,first,last))
    trial("hue-x",GradientRamp(375,0,111,0,first,last,shape=BILINEAR,
          spread=REFLECT,transition=SINE,mix=HSV_CW,stops=stops))
    trial("hue-y",GradientRamp(0,375,0,111,first,last,shape=BILINEAR,
          spread=REFLECT,transition=SINE,mix=HSV_CW,stops=stops))
    trial("diagonal",GradientRamp(0,0,1024,1024,first,last,shape=LINEAR))
    trial("radial",GradientRamp(512,512,1024,512,first,last,shape=RADIAL))
