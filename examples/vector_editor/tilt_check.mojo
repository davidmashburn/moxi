"""Analytic response, replay, bounded correction/prediction, commit and CPU."""
from std.collections import List
from std.math import sin, cos, sqrt, abs, isfinite
from std.memory import bitcast
from std.sys import size_of
from std.testing import assert_true, assert_equal
from moxi_vector.ink import (
    InkSample,
    InkBrush,
    InkVertex,
    LiveInk,
    BrushTip,
    InkState,
    ink_quad,
)
from moxi_vector.archive import encode_mark, decode_mark
from moxi_vector.studio import Mark, Studio
from moxi_vector.svg_ink import svg_ink
from moxi_vector.tilt import (
    TiltState,
    TiltNib,
    tilt_nib,
    tilt_width,
    tilt_prediction_width,
    PI,
    TILT_FULL,
    TILT_OFF,
)


@fieldwise_init
struct TiltEvent(ImplicitlyCopyable):
    var sample: InkSample
    var altitude: Float64
    var azimuth: Float64
    var flags: UInt32


def fixture(i: Int, count: Int, kind: Int) -> TiltEvent:
    var t = Float64(i) / Float64(max(1, count - 1))
    var x: Float64 = 20 + 240 * t
    var y: Float64 = 50
    var p: Float64 = 0.55 + 0.4 * sin(t * PI * 3)
    var altitude: Float64 = PI / 4
    var azimuth: Float64 = -PI / 3 + PI * t
    if kind == 1:
        x = 140
        y = 12 + 76 * t
    elif kind == 2:
        x = 140 + 100 * cos(2 * PI * t)
        y = 50 + 36 * sin(2 * PI * t)
        azimuth = 0
        altitude = PI / 6
    elif kind == 3:
        var phase = (i * 8) % max(1, count - 1)
        var u = Float64(phase) / Float64(max(1, count - 1))
        y = 15 + 70 * abs(2 * u - 1)
        azimuth = 0.7
    elif kind == 4:
        x = 140
        y = 50
    elif kind == 5:
        altitude = (60 + 30 * t) * PI / 180
        azimuth = -PI + 2 * PI * t
    elif kind == 6:
        y = 50 + 25 * sin(4 * PI * t) + 8 * sin(10 * PI * t)
        azimuth = -0.6 + 0.8 * sin(3 * PI * t)
        altitude = (35 + 35 * t) * PI / 180
    elif kind == 7:
        x = 20 + 240 * (1 - abs(2 * t - 1))
        azimuth = 0.2
    elif kind == 8:
        var u = Float64(i // 8) / Float64(max(1, (count - 1) // 8))
        x = 20 + 240 * u
        y = 50 + 30 * sin(u * PI * 4)
    return TiltEvent(
        InkSample(i + 1, x, y, p, 100 + Float64(i) / 240), altitude, azimuth, 5
    )


def exact(a: Float64, b: Float64) raises:
    assert_equal(bitcast[DType.uint64](a), bitcast[DType.uint64](b))


def vertex(a: InkVertex, b: InkVertex) raises:
    exact(a.x, b.x)
    exact(a.y, b.y)
    exact(a.width, b.width)


def close(a: Float64, b: Float64, tolerance: Float64 = 1e-11) raises:
    assert_true(abs(a - b) <= tolerance)


def same(a: LiveInk, b: LiveInk) raises:
    assert_equal(len(a.points), len(b.points))
    for i in range(len(a.points)):
        vertex(a.points[i], b.points[i])
    assert_equal(len(a.quads), len(b.quads))
    for i in range(len(a.quads)):
        vertex(a.quads[i].a, b.quads[i].a)
        vertex(a.quads[i].b, b.quads[i].b)
        vertex(a.quads[i].c, b.quads[i].c)
        vertex(a.quads[i].d, b.quads[i].d)


def oracle(live: LiveInk, events: List[TiltEvent]) raises:
    var full = LiveInk(live.brush)
    full.reserve(len(events))
    full.begin()
    for e in events:
        assert_true(full.append(e.sample))
    for i in range(len(events)):
        var a = events[max(0, i - 1)].sample
        var b = events[min(len(events) - 1, i + 1)].sample
        var e = events[i]
        var p = full.points[i]
        p.width = tilt_width(
            full.brush.pressure_width(e.sample.pressure),
            b.x - a.x,
            b.y - a.y,
            tilt_nib(e.altitude, e.azimuth, e.flags),
        )
        full.points[i] = p
    for i in range(1, len(events)):
        full.quads[i - 1] = ink_quad(full.points[i - 1], full.points[i])
    same(live, full)
    for i in range(len(events)):
        exact(live.samples[i].pressure, events[i].sample.pressure)
        exact(live.samples[i].x, events[i].sample.x)
        exact(live.samples[i].y, events[i].sample.y)
        assert_equal(live.samples[i].id, events[i].sample.id)


def check_kernel() raises:
    var flat = tilt_nib(PI / 4, 0, 5)
    close(tilt_width(22, 1, 0, flat), 4.4)
    close(tilt_width(22, 0, 1, flat), 22)
    close(tilt_width(22, 1, 0, tilt_nib(PI / 4, PI / 2, 5)), 22)
    exact(tilt_width(22, 0, 0, flat), 22)
    for i in range(1000):
        var az = -PI + 2 * PI * Float64(i) / 999
        var a = tilt_nib(PI / 4, az, 5)
        var b = tilt_nib(PI / 4, az + 2 * PI, 5)
        var c = tilt_nib(PI / 4, az + PI, 5)
        var w = tilt_width(22, sin(az * 0.7), cos(az * 0.7), a)
        close(w, tilt_width(22, sin(az * 0.7), cos(az * 0.7), b))
        close(w, tilt_width(22, sin(az * 0.7), cos(az * 0.7), c))
        assert_true(w >= 4.4 - 1e-12 and w <= 22 + 1e-12)
    # Smooth transition and exact return to fixed Angle at80degrees.
    for limit in [TILT_FULL, TILT_OFF]:
        var left = tilt_width(22, 1, 0, tilt_nib(limit - 1e-8, PI / 2, 5))
        var right = tilt_width(22, 1, 0, tilt_nib(limit + 1e-8, PI / 2, 5))
        close(left, right, 1e-10)
        left = tilt_prediction_width(22, 1, 0, tilt_nib(limit - 1e-8, 0, 5))
        right = tilt_prediction_width(22, 1, 0, tilt_nib(limit + 1e-8, 0, 5))
        close(left, right, 1e-10)
    var upright = tilt_nib(TILT_OFF, 0, 5)
    exact(tilt_prediction_width(22, 1, 0, upright), tilt_width(22, 1, 0, upright))
    close(tilt_prediction_width(22, 1, 0, upright), 22*sqrt(0.28))
    var invalid = bitcast[DType.float64](UInt64(0x7FF8000000000000))
    for a in [Float64(-1.0), PI / 2, Float64(2.0), invalid]:
        exact(tilt_nib(a, 0, 5).weight, 0)
    for z in [PI * 9, invalid]:
        exact(tilt_nib(PI / 4, z, 5).weight, 0)
    print(
        "PASS analytic widths, wrap,180degree symmetry, bounds, continuity, malformed angles"
    )


def check_fallback() raises:
    for scenario in range(8):
        var a = LiveInk(InkBrush(22, 2.2, BrushTip.ANGLED, 0.5))
        var b = LiveInk(a.brush)
        var state = TiltState()
        state.begin(a)
        b.begin()
        for i in range(300):
            var e = fixture(i, 300, 6)
            var alt: Float64 = PI / 4
            var az: Float64 = 0.3
            var flags: UInt32 = 5
            if scenario == 0:
                flags = 0
            elif scenario == 1:
                flags = 1
            elif scenario == 2:
                flags = 4
            elif scenario == 3:
                alt = PI / 2
            elif scenario == 4:
                alt = TILT_OFF
            elif scenario == 5:
                alt = -1
            elif scenario == 6:
                az = 1e100
            else:
                alt = bitcast[DType.float64](UInt64(0x7FF8000000000000))
            assert_true(state.append(a, e.sample, alt, az, flags))
            assert_true(b.append(e.sample))
            same(a, b)
        for i in range(16):
            var e = fixture(300 + i, 400, 6)
            assert_true(state.append_prediction(a, e.sample, PI / 2, 0, 5))
            assert_true(b.append_prediction(e.sample))
            vertex(a.predicted_points[i], b.predicted_points[i])
        same(a, b)
    print(
        "PASS exact whole-geometry fallback for finger/mouse/missing/vertical/invalid +16 predictions"
    )


def check_replay() raises:
    for kind in range(9):
        var live = LiveInk(InkBrush(22, 2.2, BrushTip.ANGLED, 0.5))
        live.reserve(600)
        var state = TiltState()
        state.begin(live)
        var events = List[TiltEvent](capacity=600)
        for i in range(600):
            var e = fixture(i, 600, kind)
            assert_true(
                state.append(live, e.sample, e.altitude, e.azimuth, e.flags)
            )
            events.append(e)
            if i % 61 == 0:
                oracle(live, events)
        oracle(live, events)
        # Oldest correctable input plus neighbor lies at the ring boundary.
        for index in [472, 473, 598, 599, 501, 472]:
            var e = events[index]
            e.azimuth += 0.8
            e.altitude = PI / 5
            e.sample.y += 0.1
            e.sample.pressure = 0.9
            assert_true(
                state.append(live, e.sample, e.altitude, e.azimuth, e.flags)
            )
            events[index] = e
            oracle(live, events)
        var before = live.points.copy()
        var rejected = events[471]
        assert_true(not state.append(live, rejected.sample, 0, 0, 5))
        rejected = events[599]
        rejected.sample.time = 0
        assert_true(not state.append(live, rejected.sample, 0, 0, 5))
        for i in range(len(before)):
            vertex(before[i], live.points[i])
        # Coalesced delivery is a loop of the same sample API, no batch state.
        var replay = LiveInk(live.brush)
        var replay_state = TiltState()
        replay_state.begin(replay)
        for first in range(0, 600, 17):
            for i in range(first, min(first + 17, 600)):
                var e = events[i]
                assert_true(
                    replay_state.append(
                        replay, e.sample, e.altitude, e.azimuth, e.flags
                    )
                )
        same(live, replay)
        # Existing compact mark frame preserves exact computed widths.
        var document = Studio()
        document.append_mark(Mark(live.points.copy(), 0x2040807F))
        var encoded = encode_mark(document.marks[0])
        var restored = decode_mark(encoded)
        assert_equal(restored.color, UInt32(0x2040807F))
        for i in range(len(before)):
            vertex(restored.points[i], before[i])
        assert_equal(
            svg_ink(restored.points, restored.color),
            svg_ink(before, restored.color),
        )
        document.undo()
        document.redo()
        for i in range(len(before)):
            vertex(document.marks[0].points[i], before[i])
        live.finish()
        assert_equal(len(live.predictions), 0)
        assert_true(
            not state.append(live, InkSample(601, 0, 0, 1, 103), 0, 0, 5)
        )
        state.begin(live)
        assert_true(state.append(live, InkSample(1, 1, 1), PI / 4, 0, 5))
        live.cancel()
        assert_equal(len(live.points), 0)
    print(
        "PASS9 fixtures, all-point replay,128-window boundary/corrections, coalescing, exact commit/archive/SVG/history/cancel"
    )


def check_attach() raises:
    var document = Studio()
    document.diameter = 22
    document.smooth = 0.5
    document.tip = BrushTip.ANGLED
    var first = fixture(0, 60, 6)
    assert_true(document.start(first.sample))
    var revision = document.revision
    var state = TiltState()
    assert_true(
        state.attach_start(
            document.live, first.altitude, first.azimuth, first.flags
        )
    )
    assert_equal(document.revision, revision)
    var expected = LiveInk(document.live.brush)
    var expected_state = TiltState()
    expected_state.begin(expected)
    assert_true(
        expected_state.append(
            expected, first.sample, first.altitude, first.azimuth, first.flags
        )
    )
    for i in range(1, 60):
        var e = fixture(i, 60, 6)
        assert_true(
            state.append(
                document.live, e.sample, e.altitude, e.azimuth, e.flags
            )
        )
        assert_true(
            expected_state.append(
                expected, e.sample, e.altitude, e.azimuth, e.flags
            )
        )
    same(document.live, expected)
    assert_true(not state.attach_start(document.live, 0, 0, 0))
    document.commit()
    assert_equal(len(document.marks), 1)
    for i in range(60):
        vertex(document.marks[0].points[i], expected.points[i])
    print(
        "PASS attach after Studio.start, no history reset, normal Studio.commit"
    )


def check_predictions() raises:
    var live = LiveInk(InkBrush(22, 2.2, BrushTip.ANGLED, 0.5))
    live.reserve(80)
    var state = TiltState()
    state.begin(live)
    for i in range(40):
        var e = fixture(i, 80, 6)
        assert_true(
            state.append(live, e.sample, e.altitude, e.azimuth, e.flags)
        )
    var actual = live.points.copy()
    for i in range(16):
        var e = fixture(40 + i, 80, 6)
        assert_true(
            state.append_prediction(live, e.sample, e.altitude, e.azimuth, 13)
        )
        for j in range(len(actual)):
            vertex(actual[j], live.points[j])
        for j in range(len(live.predictions)):
            var p = live.predictions[j]
            var a = live.samples[39] if j == 0 else live.predictions[j - 1]
            var b = live.predictions[min(j + 1, len(live.predictions) - 1)]
            var source = fixture(40 + j, 80, 6)
            close(
                live.predicted_points[j].width,
                tilt_width(
                    live.brush.pressure_width(p.pressure),
                    b.x - a.x,
                    b.y - a.y,
                    tilt_nib(source.altitude, source.azimuth, 13),
                ),
            )
    assert_true(
        not state.append_prediction(
            live, InkSample(100, 0, 0, 1, 1000), PI / 4, 0, 13
        )
    )
    var e = fixture(40, 80, 6)
    assert_true(state.append(live, e.sample, e.altitude, e.azimuth, e.flags))
    assert_equal(len(live.predictions), 0)
    live.clear_predictions()
    e = fixture(41, 80, 6)
    assert_true(
        state.append_prediction(live, e.sample, e.altitude, e.azimuth, 13)
    )
    live.finish()
    assert_equal(len(live.predictions), 0)
    print(
        "PASS predictions bounded16, local<=2 updates, actual immutable, clear/new actual/finish"
    )


def main() raises:
    check_kernel()
    check_fallback()
    check_replay()
    check_predictions()
    check_attach()
    assert_true(size_of[TiltState]() <= 4096)
