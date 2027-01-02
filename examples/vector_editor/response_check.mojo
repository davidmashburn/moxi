"""Velocity, pressure, prediction, correction and preset response contracts."""
from std.time import perf_counter_ns
from moxi_vector.ink import InkSample, InkBrush, BrushTip, LiveInk
from moxi_vector.taper import Taper
from moxi_vector.ink import InkVertex
from moxi_vector.tilt import TiltState
from moxi_vector.studio import Studio
import response_panel as rp


def run(tip: BrushTip, zoom: Float64) raises:
    var samples: List[InkSample] = [
        InkSample(1,0,0,1,1),
        InkSample(2,600/zoom,0,1,2),
        InkSample(3,0,0,1,3),
        InkSample(4,300/zoom,0,0.25,3),
    ]
    var brush = InkBrush(12,2,tip,0,1,zoom)
    var ink = LiveInk(brush)
    ink.begin()
    assert ink.append(samples[0]) and ink.points[0].width == 12
    assert ink.append_prediction(samples[1])
    var width = ink.predicted_points[0].width
    if tip == BrushTip.ANGLED:
        assert abs(width*width-49*0.28) < 1e-12
    else:
        assert width == 7
    assert ink.points[0].width == 12
    assert ink.append(samples[1]) and ink.points[1].width == width
    for i in range(2,4):
        assert ink.append(samples[i])
    assert len(ink.predictions) == 0
    assert brush.response(samples[0],samples[1],samples[2]) == 7
    assert brush.response(samples[1],samples[2],samples[3]) == 7
    assert brush.response(samples[2],samples[3],samples[3]) == 4.5
    var tilt = TiltState()
    var fallback = LiveInk(brush)
    tilt.begin(fallback)
    if tip == BrushTip.ANGLED:
        for i in range(4):
            assert tilt.append(fallback,samples[i],0,0,0)
        for j in range(4):
            assert abs(fallback.points[j].width-ink.points[j].width) < 1e-12
    samples[1] = InkSample(2,200/zoom,0,0.75,1.5)
    assert ink.append(samples[1])
    assert ink.last_geometry_updates <= 12
    var rebuilt = LiveInk(brush)
    rebuilt.begin()
    for p in samples:
        assert rebuilt.append(p)
    for i in range(4):
        assert rebuilt.points[i].width == ink.points[i].width
        if i:
            assert rebuilt.quads[i-1].b.x == ink.quads[i-1].b.x
            assert rebuilt.quads[i-1].d.y == ink.quads[i-1].d.y
    assert not ink.append(InkSample(2,12,0,1,4))


def stable(tip: BrushTip, scale: Float64) raises:
    var brush = InkBrush(12,2,tip,1,0.5,scale,True)
    var ink = LiveInk(brush)
    var plain = LiveInk(InkBrush(12,2,tip,0,0.5,scale))
    ink.begin()
    plain.begin()
    for i in range(300):
        var y = 1.0 if i%2 else -1.0
        var sample = InkSample(i,Float64(i)/scale,y/scale,Float64(i%10)/10,Float64(i)/240)
        assert ink.append(sample)
        assert plain.append(sample)
        assert ink.points[i].x == sample.x and ink.points[i].y == sample.y
        assert ink.last_geometry_updates <= 16
    var worst: Float64 = 0
    for i in range(4,296):
        worst = max(worst,abs(ink.points[i].y)*scale)
        assert ink.points[i].width == plain.points[i].width
    assert worst < 0.05
    assert ink.append_prediction(InkSample(300,300,300,1,2))
    assert len(ink.points) == 300 and ink.points[0].y == -1/scale
    var pos = len(ink.points)-LiveInk.CORRECTION_WINDOW
    var corrected = InkSample(pos,Float64(pos)/scale,100/scale,0.2,Float64(pos)/240)
    assert ink.append(corrected)
    assert ink.last_geometry_updates <= 22 and not len(ink.predicted_points)
    assert abs(ink.points[pos].y-corrected.y)*scale <= 3
    var rebuilt = LiveInk(brush)
    rebuilt.begin()
    for sample in ink.samples:
        assert rebuilt.append(sample)
    for i in range(300):
        assert ink.points[i].x == rebuilt.points[i].x
        assert ink.points[i].y == rebuilt.points[i].y
        assert ink.points[i].width == rebuilt.points[i].width
        if i > 0:
            assert ink.quads[i-1].a.x == rebuilt.quads[i-1].a.x and ink.quads[i-1].c.y == rebuilt.quads[i-1].c.y
    if tip == BrushTip.ROUND:
        print("Steady peak after alternating +/- 1pt jitter",worst,"at scale",scale)


def tilt_correction(filtered: Bool) raises:
    var brush = InkBrush(12,2,BrushTip.ANGLED,0,0.3,1,True,75,filtered)
    var direct = LiveInk(brush)
    var late = LiveInk(brush)
    var a = TiltState()
    var b = TiltState()
    a.begin(direct)
    b.begin(late)
    var pos = 300-LiveInk.CORRECTION_WINDOW
    var corrected = InkSample(pos,Float64(pos),30,0.25,Float64(pos)/240)
    for i in range(300):
        var sample = InkSample(i,Float64(i),Float64(i%3),1,Float64(i)/240)
        assert a.append(direct,corrected if i == pos else sample,0.2,0.9 if i == pos else 1.5,5)
        assert b.append(late,sample,0.2,1.5,5)
    assert b.append(late,corrected,0.2,0.9,5)
    for i in range(300):
        assert late.points[i].x == direct.points[i].x and late.points[i].y == direct.points[i].y
        assert late.points[i].width == direct.points[i].width
        if i > 0:
            assert late.quads[i-1].a.x == direct.quads[i-1].a.x and late.quads[i-1].c.y == direct.quads[i-1].c.y
    var straight = LiveInk(brush)
    straight.begin()
    for i in [0,1,5,10,18,19,26,56,60]:
        assert straight.append(InkSample(i,Float64(i),Float64(2*i)))
    for i in range(len(straight.samples)):
        assert straight.points[i].x == straight.samples[i].x and straight.points[i].y == straight.samples[i].y
    assert straight.append(InkSample(61,60,120,0))
    assert straight.points[8].x == 60 and straight.points[8].y == 120


def taper_contracts() raises:
    var line: List[InkVertex] = [InkVertex(0,0,10),InkVertex(60,80,20)]
    var ends = Taper(20,30)
    var sparse = line.copy()
    assert ends.apply(sparse,4)
    assert len(sparse) == 4 and sparse[0].width == 1 and sparse[3].width == 2
    assert sparse[1].x == 12 and sparse[1].y == 16 and sparse[1].width == 12
    assert sparse[2].x == 42 and sparse[2].y == 56 and sparse[2].width == 17
    var dense = List[InkVertex]()
    for distance in [0,0,10,20,45,70,85,100,100]:
        var d = Float64(distance)
        dense.append(InkVertex(0.6*d,0.8*d,10+d/10))
    assert ends.apply(dense,15) and len(dense) == 9
    for i in range(len(dense)):
        var d = dense[i].x/0.6
        assert abs(dense[i].width-(10+d/10)*ends.factor(d/100)) < 1e-10
    var elbow: List[InkVertex] = [InkVertex(0,0,8),InkVertex(0,25,4),InkVertex(75,25,8)]
    assert Taper(50,50).apply(elbow,6) and len(elbow) == 4
    assert elbow[1].width == 2.2 and elbow[2].x == 25 and elbow[2].y == 25
    var bounded = line.copy()
    assert Taper(0,10).apply(bounded,2) and len(bounded) == 2
    assert bounded[0].width == 10 and bounded[1].width == 2
    var dot: List[InkVertex] = [InkVertex(0,0,10),InkVertex(0,0,4)]
    assert not ends.apply(dot,4) and dot[0].width == 10 and dot[1].width == 4
    _ = dot.pop()
    assert not ends.apply(dot,4) and dot[0].width == 10
    assert not Taper().apply(line,4) and not Taper(51,0).apply(line,4)
    assert not Taper(0,-1).apply(line,4) and len(line) == 2 and line[1].width == 20
    var long = List[InkVertex](capacity=65536)
    for i in range(65536):
        long.append(InkVertex(Float64(i),Float64(i%2),10))
    var before = perf_counter_ns()
    var changed = Taper(21,31).apply(long,65538)
    var elapsed = perf_counter_ns()-before
    assert changed and len(long) == 65538 and long[65537].width == 1
    print("Taper 65536 vertices on lift us",Float64(elapsed)/1000,"capacity",long.capacity())


def tip_contracts() raises:
    var profile = rp.Response()
    profile.action(rp.START_TIP,1)
    profile.action(rp.END_TIP,0.25)
    assert profile.taper.start_tip == 90 and profile.taper.end_tip == 30
    assert profile.taper.custom_tips() and not profile.taper.enabled()
    assert profile.taper.factor(0) == 1 and profile.taper.factor(1) == 1
    profile.action(rp.START_LENGTH,1)
    profile.action(rp.END_LENGTH,1)
    var varying: List[InkVertex] = [InkVertex(0,0,10),InkVertex(0,0,20),InkVertex(25,0,4),
                                    InkVertex(75,0,8),InkVertex(100,0,20),InkVertex(100,0,10)]
    assert profile.taper.apply(varying,8) and len(varying) == 7
    var expected: List[Float64] = [9,18,3.8,6,5.2,6,3]
    for i in range(len(expected)):
        assert abs(varying[i].width-expected[i]) < 1e-10
    assert varying[3].x == 50
    profile.action(rp.CLEAR_ENDS,0)
    assert not profile.taper.custom_tips() and not profile.taper.enabled()
    profile.action(rp.END_TIP,1)
    profile.action(rp.END_LENGTH,0.5)
    assert profile.taper.factor(0) == 1 and profile.taper.factor(1) == 0.9
    profile.action(rp.RESET,0)
    assert not profile.taper.custom_tips() and not profile.taper.enabled()
    for bad in [9,91]:
        assert not Taper(20,30,bad,45).valid() and not Taper(20,30,45,bad).valid()
    for limit in [2,3,4]:
        var flick: List[InkVertex] = [InkVertex(0,0,10),InkVertex(60,80,20)]
        assert Taper(20,30,80,25).apply(flick,limit) and len(flick) == limit
        assert flick[0].width == 8 and flick[limit-1].width == 5
        if limit > 2:
            assert flick[1].width == 12 and flick[1].x == 12
        if limit > 3:
            assert flick[2].width == 17 and flick[2].x == 42
    for limit in [65536,65538]:
        var long = List[InkVertex](capacity=limit)
        for i in range(65536):
            long.append(InkVertex(Float64(i),Float64(i%2),10))
        var start = perf_counter_ns()
        var changed = Taper(21,31,70,30).apply(long,limit)
        var elapsed = perf_counter_ns()-start
        assert changed and len(long) == limit and long.capacity() == limit
        assert long[0].width == 7 and long[limit-1].width == 3
        print("Custom tips 65536 lift us",Float64(elapsed)/1000,"capacity",limit)


def pressure_curves() raises:
    for m in range(10,91):
        var brush = InkBrush(12,2,midpoint=m)
        assert brush.pressure_width(-0.1) == 2 and brush.pressure_width(1.1) == 12
        assert abs(brush.pressure_width(0.5)-(2+Float64(m)/10)) < 1e-12
        var last: Float64 = 0
        for i in range(1001):
            var p = Float64(i)/1000
            var width = brush.pressure_width(p)
            assert 2.0 <= width <= 12.0 and width > last
            if m == 50:
                assert width == 2+10*p
            last = width
    for invalid in [-100,0,9,91,100]:
        assert InkBrush(12,2,midpoint=invalid).pressure_width(0.5) == 7
    var profile = rp.Response()
    profile.action(rp.MIDPOINT,0)
    assert profile.midpoint == 10
    profile.action(rp.MIDPOINT,1)
    assert profile.midpoint == 90
    profile.action(rp.SOFT,0)
    assert profile.midpoint == 75
    profile.action(rp.LINEAR,0)
    assert profile.midpoint == 50
    profile.action(rp.FIRM,0)
    assert profile.midpoint == 25
    profile.action(rp.RESET,0)
    assert profile.midpoint == 50
    var a = InkSample(1,0,0,0.5,1)
    var b = InkSample(2,600,0,0.5,2)
    var ink = LiveInk(InkBrush(12,2,speed=1,midpoint=75))
    ink.begin()
    assert ink.append(a) and ink.points[0].width == 9.5
    assert ink.append_prediction(b) and ink.predicted_points[0].width == 5.75
    assert ink.append(b) and not len(ink.predicted_points)
    assert ink.points[1].width == 5.75 and ink.samples[1].pressure == 0.5
    b.pressure = 0.25
    assert ink.append(b) and ink.points[1].width == 4.5 and ink.last_geometry_updates <= 12
    var studio = Studio()
    studio.diameter = 10
    assert studio.start(a,False,0.2,midpoint=25)
    assert studio.live.points[0].width == 4
    studio.cancel()
    assert studio.start(a,True,0.2,midpoint=75) and studio.live.points[0].width == 10
    print("Pressure curve endpoints, monotonicity, controls, prediction, speed and correction passed")


def smooth_pressure() raises:
    var profile = rp.Response()
    assert not profile.smooth_pressure
    profile.action(rp.SMOOTH_PRESSURE,0)
    profile.action(rp.SOFT,0)
    assert profile.smooth_pressure and not profile.steady and profile.midpoint == 75
    profile.action(rp.RESET,0)
    assert not profile.smooth_pressure
    var ink = LiveInk(InkBrush(12,2,smooth_pressure=True))
    var alternating = [0.0,1.0,0.0,1.0,0.0]
    ink.begin()
    for i in range(5):
        var p = InkSample(2*i,Float64(i),0,alternating[i])
        assert ink.append(p) and ink.points[i].width == 2+10*alternating[i]
        assert ink.last_geometry_updates <= 8
        assert ink.append_prediction(InkSample(2*i+1,Float64(i)+0.5,0,0.8))
        assert ink.points[i].width == 2+10*alternating[i]
    ink.finish()
    assert not len(ink.predictions)
    for i in range(5):
        assert ink.samples[i].pressure == alternating[i]
        assert ink.points[i].width == Float64(7 if 0 < i < 4 else 2)
        assert ink.points[i].x == Float64(i)
    # The impulse keeps half its height. Linear pressure ramps survive exactly.
    for accent in [False,True]:
        ink.begin()
        for i in range(5):
            var reading = Float64(i == 2) if accent else Float64(i)/4
            assert ink.append(InkSample(i,Float64(i),0,reading))
        for i in range(5):
            var level = Float64(2-abs(i-2))/4 if accent else Float64(i)/4
            assert ink.points[i].width == 2+10*level
    ink.begin()
    for i in range(500):
        # Tied timestamps are common in coalesced input.
        assert ink.append(InkSample(i,Float64(i),0,0.3,1))
    for i in range(500):
        assert abs(ink.points[i].width-5) < 1e-12
    for count in [3,7,8,64]:
        var taper = LiveInk(InkBrush(12,2,BrushTip.TAPER,smooth_pressure=True))
        var reference = LiveInk(InkBrush(12,2,BrushTip.TAPER))
        taper.begin()
        reference.begin()
        for i in range(count):
            assert taper.append(InkSample(i,Float64(i),0,Float64(i%2)))
            var expected = Float64(i%2) if i == 0 or i == count-1 else 0.5
            assert reference.append(InkSample(i,Float64(i),0,expected))
        for i in range(count):
            assert taper.points[i].width == reference.points[i].width
    var a = InkSample(0,0,0,-1e308,0)
    var b = InkSample(1,600,0,1e308,1)
    var c = InkSample(2,1200,0,-1e308,2)
    var brush = InkBrush(12,2,speed=1,midpoint=75,smooth_pressure=True)
    # Clip first, then average, curve, minimum and speed, in that order.
    assert brush.response(a,b,c) == 5.75 and brush.response(a,b,c,prediction=True) == 7
    var s = Studio()
    assert s.start(a,True,smooth_pressure=True) and not s.live.brush.smooth_pressure
    assert s.live.append(b) and s.live.append(c) and s.live.points[1].width == s.diameter
    s.cancel()
    assert s.start(a,smooth_pressure=True) and s.live.brush.smooth_pressure
    assert s.live.append(b) and s.live.append(c)
    assert abs(s.live.points[1].width-3.3) < 1e-9
    s.cancel()
    assert not s.active and not len(s.live.points) and not len(s.marks)
    print("Smoothed pressure, alternating input, ramp, impulse, prediction and cancellation passed")


def pressure_time(filtered: Bool) raises:
    var ink = LiveInk(InkBrush(12,2,smooth_pressure=filtered))
    ink.reserve(100000)
    for repeat in range(2):
        ink.begin()
        var start = perf_counter_ns()
        for i in range(100000):
            assert ink.append(InkSample(i,Float64(i),0,Float64(i%2),Float64(i)/240))
        var elapsed = perf_counter_ns()-start
        assert ink.points[150].width == Float64(7 if filtered else 2)
        assert ink.points[99999].width == 12 and ink.geometry_updates < 900000
        if repeat:
            print("100000 pressure samples, smoothing",filtered,"ns",elapsed)


def main() raises:
    pressure_time(False)
    pressure_time(True)
    pressure_curves()
    taper_contracts()
    tip_contracts()
    tilt_correction(False)
    tilt_correction(True)
    smooth_pressure()
    var responses = rp.Response()
    responses.action(rp.MINIMUM,0.5)
    responses.action(rp.SPEED,0.01)
    assert responses.minimum == 0.5 and responses.speed < -0.95
    responses.action(rp.SPEED,0.51)
    assert responses.speed == 0
    responses.action(rp.RESET,0)
    assert responses.minimum == 0.1 and responses.speed == 0
    for zoom in [0.5,1.0,10.0]:
        stable(BrushTip.ROUND,zoom)
        stable(BrushTip.TAPER,zoom)
        stable(BrushTip.ANGLED,zoom)
        run(BrushTip.ROUND,zoom)
        run(BrushTip.TAPER,zoom)
        run(BrushTip.ANGLED,zoom)
    var first = InkSample(1,0,0,1,1)
    var slow = InkSample(2,60,0,1,2)
    var fast = InkSample(2,6000,0,1,2)
    var broad = InkBrush(12,2,speed=-1)
    var narrow = InkBrush(12,2,speed=1)
    assert broad.response(first,slow,slow) < broad.response(first,fast,fast)
    assert narrow.response(first,slow,slow) > narrow.response(first,fast,fast)
    var s = Studio()
    assert s.start(first,True,0.2,1,2)
    assert s.live.append(fast) and s.live.points[1].width == s.diameter
    var ink = LiveInk(narrow)
    ink.reserve(100000)
    ink.begin()
    var start = perf_counter_ns()
    for i in range(100000):
        assert ink.append(InkSample(i,Float64(i),0,0.8,Float64(i)/240))
    var elapsed = perf_counter_ns()-start
    assert ink.geometry_updates < 10*100000
    print("Velocity, pressure, tied times, reversal, corrections, zoom and Tilt passed")
    print("100000 accepted samples ns",elapsed,"geometry updates",ink.geometry_updates)
    ink.brush.steady = True
    ink.begin()
    start = perf_counter_ns()
    for i in range(100000):
        assert ink.append(InkSample(i,Float64(i),Float64(i%3),0.8,Float64(i)/240))
    elapsed = perf_counter_ns()-start
    assert ink.geometry_updates <= 16*100000
    print("100000 Steady samples ns",elapsed,"geometry updates",ink.geometry_updates)
