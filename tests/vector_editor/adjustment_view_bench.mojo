"""Measure scheduler callbacks to the first visible pixel and a complete 4K preview."""
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane
from moxi.pixel_adjustment import PixelAdjustment, NEGATIVE, BRIGHTNESS, COLORIZE, BLUR, SHARPEN
from moxi_vector.studio import PixelOrigin
from moxi_vector.visibility import InkBounds
from pixel_tools import PixelJob, MAX_BATCHES, ADJUST_TILES
from pixel_invert_bench import fixture


def measure(mut plane: PixelPlane, kind: Int, focus: Bool, gaussian: Bool = False) raises:
    # Straddle a channel wrap. A linear gradient stays unchanged under blur.
    var edge = kind == BLUR or kind == SHARPEN
    var x = 1932 if edge else 1920
    var y = 1081 if edge else 1080
    var view = InkBounds(Float64(x-8),Float64(y-6),Float64(x+8),Float64(y+6))
    var before = plane.sample(x,y)
    var job = PixelJob()
    plane.begin()
    var amount = 100 if kind == NEGATIVE or kind == SHARPEN else 10 if kind == BRIGHTNESS else 4 if kind == BLUR else 0
    job.effect = PixelAdjustment(plane,kind,amount,gaussian=gaussian)
    var calls = 0
    var first = 0
    var elapsed = 0
    while not job.ready:
        var start = Int(perf_counter_ns())
        var deadline = start+1_500_000
        if focus:
            job.advance_effect(plane,PixelOrigin(0,0),view,deadline)
        else:
            # The previous two-tile loop in PixelJob.advance.
            for _ in range(MAX_BATCHES):
                job.ready = job.effect.value().advance(plane,ADJUST_TILES)
                if job.ready or Int(perf_counter_ns()) >= deadline:
                    break
        elapsed += Int(perf_counter_ns())-start
        calls += 1
        if not first and plane.sample(x,y) != before:
            first = calls
    print("focused" if focus else "original",kind,first,calls,elapsed,plane.pending_count(),
          plane.sample(x,y),plane.sample(3839,2159),gaussian)
    plane.cancel()


def main() raises:
    var plane = fixture()
    for i in range(12):
        for j in range(3):
            var kind = NEGATIVE if j == 0 else BRIGHTNESS if j == 1 else COLORIZE
            measure(plane,kind,i%2 == 0)
            measure(plane,kind,i%2 != 0)
        for j in range(3):
            var kind = BLUR if j < 2 else SHARPEN
            measure(plane,kind,i%2 == 0,gaussian=j == 1)
            measure(plane,kind,i%2 != 0,gaussian=j == 1)
