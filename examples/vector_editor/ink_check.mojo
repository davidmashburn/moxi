"""Deterministic geometry, lifecycle and matched full/incremental replay probe."""
from std.collections import List
from std.math import sin, cos, isfinite
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi_vector.ink import AngleNib, BrushTip, InkSample, InkBrush, InkVertex, InkQuad, InkState, LiveInk, ink_quad, rebuild_ink


def equal_vertex(a: InkVertex, b: InkVertex) raises:
    assert_equal(a.x, b.x)
    assert_equal(a.y, b.y)
    assert_equal(a.width, b.width)
    assert_true(isfinite(a.x) and isfinite(a.y) and isfinite(a.width))


def equal_geometry(ink: LiveInk, points: List[InkVertex], quads: List[InkQuad]) raises:
    assert_equal(len(ink.points), len(points))
    assert_equal(len(ink.quads), len(quads))
    for i in range(len(points)):
        equal_vertex(ink.points[i], points[i])
    for i in range(len(quads)):
        equal_vertex(ink.quads[i].a, quads[i].a)
        equal_vertex(ink.quads[i].b, quads[i].b)
        equal_vertex(ink.quads[i].c, quads[i].c)
        equal_vertex(ink.quads[i].d, quads[i].d)


def check_lifecycle() raises:
    # Independent analytic fixture: horizontal strip with a 2 -> 6 width ramp.
    var analytic = ink_quad(InkVertex(0, 0, 2), InkVertex(10, 0, 6))
    equal_vertex(analytic.a, InkVertex(0, 1, 0))
    equal_vertex(analytic.b, InkVertex(0, -1, 0))
    equal_vertex(analytic.c, InkVertex(10, -3, 0))
    equal_vertex(analytic.d, InkVertex(10, 3, 0))
    var brush = InkBrush(10, 1)
    assert_equal(brush.pressure_width(-1), Float64(1))
    assert_equal(brush.pressure_width(0.5), Float64(5.5))
    assert_equal(brush.pressure_width(2), Float64(10))
    var ink = LiveInk(InkBrush(10, 1))
    ink.reserve(64)
    ink.begin()
    assert_true(ink.append(InkSample(0, 10, 20, 0, 0)))
    assert_equal(len(ink.points), 1)
    assert_equal(ink.points[0].width, Float64(1))
    assert_equal(len(ink.quads), 0)  # Contact is a visible disc.
    var prediction = List[InkSample]()
    prediction.append(InkSample(1, 20, 30, 1, 1))
    ink.set_predictions(prediction)
    assert_equal(len(ink.samples), 1)
    assert_equal(len(ink.predicted_quads), 1)
    assert_true(ink.append(InkSample(1, 10, 20, 1, 1)))  # Stationary pressure.
    assert_equal(len(ink.predictions), 0)
    assert_equal(ink.points[1].width, Float64(10))
    assert_true(ink.append_prediction(InkSample(2, 30, 20, 0.5, 2)))
    assert_equal(len(ink.predicted_quads), 1)
    assert_true(not ink.append_prediction(InkSample(3, 30, 20, 0.5, 0)))
    ink.finish()
    assert_true(ink.state == InkState.FINISHED)
    assert_equal(len(ink.samples), 2)
    assert_true(not ink.append(InkSample(2, 30, 30, 1, 2)))
    ink.begin()
    assert_equal(len(ink.samples), 0)
    assert_true(ink.append(InkSample(0, 0, 0)))
    ink.set_predictions(prediction)
    ink.cancel()
    assert_true(ink.state == InkState.CANCELLED)
    assert_equal(len(ink.samples)+len(ink.points)+len(ink.quads)+len(ink.predictions), 0)
    # Cancellation must not poison the next stroke; rapid transitions retained.
    for i in range(1000):
        ink.begin()
        assert_true(ink.append(InkSample(0, Float64(i), 0)))
        ink.finish()
        assert_equal(len(ink.samples), 1)
    ink.begin()
    for i in range(160):
        assert_true(ink.append(InkSample(i, Float64(i), 0, 0.5, Float64(i))))
    assert_true(ink.append(InkSample(155, 155, 7, 1, 155)))
    assert_true(ink.last_geometry_updates <= 3)
    assert_equal(len(ink.samples), 160)
    assert_equal(ink.samples[155].y, Float64(7))
    assert_true(ink.append(InkSample(32, 32, 3, 0.2, 32)))
    assert_true(not ink.append(InkSample(31, 31, 3, 0.2, 31)))
    assert_true(not ink.append(InkSample(1, 1, 7, 1, 1)))
    assert_true(not ink.append(InkSample(160, 160, 0, 1, 0)))
    assert_true(not ink.append(InkSample(160, 1e15, 0, 1, 160)))
    var points = List[InkVertex]()
    var quads = List[InkQuad]()
    _ = rebuild_ink(ink.samples, ink.brush, points, quads)
    equal_geometry(ink, points, quads)
    # A bounded prediction batch is replaceable, never copied into finish.
    prediction.clear()
    for i in range(50):
        prediction.append(InkSample(160+i, Float64(i), 2, 1, 160+Float64(i)))
    ink.set_predictions(prediction)
    assert_equal(len(ink.predictions), LiveInk.MAX_PREDICTIONS)
    assert_true(not ink.append_prediction(InkSample(999, 20, 20, 1, 999)))
    ink.finish()
    assert_equal(len(ink.predictions), 0)
    assert_equal(len(ink.samples), 160)
    var committed = ink.take_finished()
    assert_equal(len(committed.points), 160)
    assert_equal(len(committed.samples), 160)
    assert_true(committed.state == InkState.FINISHED)
    assert_true(ink.state == InkState.IDLE)
    assert_equal(len(ink.points)+len(ink.samples)+len(ink.quads), 0)
    print("PASS dots, pressure at rest, predictions, bounded corrections, cancellation, 1000 rapid strokes")


def trace(count: Int) -> List[InkSample]:
    var samples = List[InkSample]()
    samples.reserve(count)
    for i in range(count):
        var t = Float64(i)*0.09
        # Tight loops, long sweeps, deliberate sharp reversals and pressure ramps.
        var x = t*2+sin(t)*50
        var y = cos(t)*50
        if i%97 == 0 and i > 0:
            x = samples[i-1].x
            y = samples[i-1].y
        if i%199 > 190:
            x = -x
        samples.append(InkSample(i, x, y, Float64(i%101)/100, Float64(i)/240))
    return samples^


def benchmark(count: Int, full_first: Bool) raises:
    var samples = trace(count)
    var ink = LiveInk(InkBrush(12, 0.2))
    ink.reserve(count)
    var prefix = List[InkSample]()
    var points = List[InkVertex]()
    var quads = List[InkQuad]()
    prefix.reserve(count)
    points.reserve(count)
    quads.reserve(count)
    var full_ns = 0
    var incremental_ns = 0
    var full_work = 0
    # Alternate execution order across repetitions to expose warmup bias.
    for pass_index in range(2):
        var full = (pass_index == 0) == full_first
        var started = perf_counter_ns()
        if full:
            for sample in samples:
                prefix.append(sample)
                full_work += rebuild_ink(prefix, ink.brush, points, quads)
            full_ns = perf_counter_ns()-started
        else:
            ink.begin()
            for sample in samples:
                if not ink.append(sample):
                    raise Error("Replay sample rejected")
            ink.finish()
            incremental_ns = perf_counter_ns()-started
    equal_geometry(ink, points, quads)
    assert_equal(len(ink.samples), count)
    assert_equal(ink.geometry_updates, 2*count-1)
    assert_equal(full_work, count*count)
    assert_true(ink.last_geometry_updates <= 2)
    print("samples=", count, " full_ms=", Float64(full_ns)/1e6,
          " incremental_ms=", Float64(incremental_ns)/1e6,
          " full_geometry_work=", full_work, " incremental_geometry_work=", ink.geometry_updates)


def check_presets() raises:
    var tips: List[BrushTip] = [BrushTip.ROUND, BrushTip.ANGLED, BrushTip.TAPER]
    for k in range(len(tips)):
        var brush = InkBrush(12, 1, tips[k], 0.8)
        var ink = LiveInk(brush)
        ink.begin()
        for i in range(48):
            var x = Float64(i)
            assert_true(ink.append(InkSample(i, x, sin(x*0.3), 0.7, x)))
            assert_equal(ink.points[i].x, x)
            assert_equal(ink.points[i].y, sin(x*0.3))
            assert_true(ink.last_geometry_updates <= 16)
        assert_true(ink.append_prediction(InkSample(48, 48, 1, 0.7, 48)))
        assert_true(ink.append(InkSample(16, 16, 1.25, 0.8, 16)))
        assert_equal(len(ink.predicted_points), 0)
        var replay = LiveInk(brush)
        replay.begin()
        for sample in ink.samples:
            assert_true(replay.append(sample))
        equal_geometry(ink, replay.points, replay.quads)
        if tips[k] == BrushTip.TAPER:
            assert_true(ink.points[0].width < ink.points[8].width)
            assert_equal(ink.points[0].width, ink.points[47].width)
        if tips[k] == BrushTip.ANGLED:
            assert_true(ink.points[0].width != ink.points[10].width)
        assert_true(ink.points[4].y != ink.samples[4].y)
    var corner = LiveInk(InkBrush(10, 2, BrushTip.ROUND, 1))
    corner.begin()
    assert_true(corner.append(InkSample(1, 0, 0)))
    assert_true(corner.append(InkSample(2, 1, 0)))
    assert_true(corner.append(InkSample(3, 1, 2)))
    equal_vertex(corner.points[1], InkVertex(1, 0, 10))


def check_angle_nib() raises:
    var brush = InkBrush(20,4,BrushTip.ANGLED)
    for i in range(-50,51):
        var dx = Float64(i)
        var dy = Float64(i+3)
        var cross = 0.5*dx+0.8660254037844386*dy
        var expected = 0.04+0.96*cross*cross/(dx*dx+dy*dy)
        assert_equal(brush.nib.gain2(dx,dy,dx*dx+dy*dy),expected)
    for degrees in [-90,-45,0,45,90]:
        var t = Float64(degrees)*0.017453292519943295
        var x = cos(t)*10
        var y = sin(t)*10
        for percent in [0,5,20,75,100,120]:
            brush.nib = AngleNib(degrees,percent)
            var ink = LiveInk(brush)
            ink.begin()
            assert_true(ink.append(InkSample(0,0,0,0.5)))
            assert_equal(ink.points[0].width,Float64(12))
            assert_true(ink.append(InkSample(1,x,y)))
            var thin = Float64(max(5,min(100,percent)))/100
            assert_true(abs(ink.points[0].width-12*thin) < 1e-12)
            assert_true(abs(ink.points[1].width-20*thin) < 1e-12)
            # Correct the last reading onto the perpendicular axis.
            assert_true(ink.append(InkSample(1,-y,x)))
            assert_true(abs(ink.points[0].width-12) < 1e-12)
            assert_true(abs(ink.points[1].width-20) < 1e-12)
            # Turn back to a thin segment, then compare with a fresh stroke.
            assert_true(ink.append(InkSample(1,x,y)))
            var replay = LiveInk(brush)
            replay.begin()
            for sample in ink.samples:
                assert_true(replay.append(sample))
            equal_geometry(ink,replay.points,replay.quads)
            assert_true(abs(ink.points[1].width-20*thin) < 1e-12)
    print("PASS adjustable nib width, angle, pressure, taps, corrections and replay")


def check_angle_predictions() raises:
    var brush = InkBrush(20,4,BrushTip.ANGLED,speed=0.6)
    brush.nib = AngleNib(0,10)
    var live = LiveInk(brush)
    var replay = LiveInk(brush)
    live.begin()
    replay.begin()
    var first = InkSample(0,0,0)
    assert_true(live.append(first) and replay.append(first))
    for i in range(1,LiveInk.MAX_PREDICTIONS+1):
        var p = InkSample(i,Float64(i*10),Float64(i//2*10),0.75,Float64(i)/120)
        assert_true(live.append_prediction(p) and replay.append(p))
        assert_equal(live.points[0].width,Float64(20))
        for j in range(i):
            equal_vertex(live.predicted_points[j],replay.points[j+1])
            var a = live.points[0] if j == 0 else live.predicted_points[j-1]
            var quad = ink_quad(a,replay.points[j+1])
            equal_vertex(live.predicted_quads[j].a,quad.a)
            equal_vertex(live.predicted_quads[j].b,quad.b)
            equal_vertex(live.predicted_quads[j].c,quad.c)
            equal_vertex(live.predicted_quads[j].d,quad.d)
    assert_true(live.append(InkSample(1,1,2)))
    assert_equal(len(live.predicted_quads)+len(live.predicted_points),0)
    print("PASS projected predictions, speed, turns, quads and actual isolation")


def main() raises:
    check_presets()
    check_angle_nib()
    check_angle_predictions()
    check_lifecycle()
    benchmark(1, True)
    benchmark(100, False)
    for repeat in range(5):
        benchmark(4000, repeat%2 == 0)
    # A long stroke demonstrates linear memory and bounded geometry updates.
    var long_ink = LiveInk()
    long_ink.reserve(100000)
    long_ink.begin()
    var started = perf_counter_ns()
    for i in range(100000):
        assert_true(long_ink.append(InkSample(i, Float64(i), Float64(i%71), Float64(i%100)/100)))
        assert_true(long_ink.last_geometry_updates <= 2)
    long_ink.finish()
    assert_equal(len(long_ink.samples), 100000)
    assert_equal(len(long_ink.quads), 99999)
    print("PASS 100000 samples; incremental_ms=", Float64(perf_counter_ns()-started)/1e6,
          " actual samples retained=", len(long_ink.samples))
