"""Measure scheduler callbacks to the first visible pixel and a complete 4K preview."""
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane
from moxi.pixel_adjustment import PixelAdjustment, NEGATIVE, BRIGHTNESS, COLORIZE
from moxi_vector.studio import PixelOrigin
from moxi_vector.visibility import InkBounds
from pixel_tools import PixelJob, MAX_BATCHES, ADJUST_TILES
from pixel_invert_bench import fixture


def measure(mut plane: PixelPlane, kind: Int, focus: Bool) raises:
    var view = InkBounds(1912,1074,1928,1086)
    var before = plane.sample(1920,1080)
    var job = PixelJob()
    plane.begin()
    job.effect = PixelAdjustment(plane,kind,100 if kind == NEGATIVE else 10 if kind == BRIGHTNESS else 0)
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
        if not first and plane.sample(1920,1080) != before:
            first = calls
    print("focused" if focus else "original",kind,first,calls,elapsed,plane.pending_count(),
          plane.sample(1920,1080),plane.sample(3839,2159))
    plane.cancel()


def main() raises:
    var plane = fixture()
    for i in range(12):
        for j in range(3):
            var kind = NEGATIVE if j == 0 else BRIGHTNESS if j == 1 else COLORIZE
            measure(plane,kind,i%2 == 0)
            measure(plane,kind,i%2 != 0)
