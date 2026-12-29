"""Drawing constraints preserve the input stream and require no artwork lookup."""
from std.time import perf_counter_ns
from moxi_vector.ink import InkSample, InkBrush, LiveInk
from moxi_vector.stroke_ring import StrokeRing
from moxi_vector.stroke_axis import StrokeAxis


def rings() raises:
    var center = InkSample(0,-10,30)
    var contact = InkSample(1,90,30,0.4,0)
    var ring = StrokeRing.through(contact,center,1)
    assert ring.enabled() and ring.radius == 100
    assert not StrokeRing.through(contact,center,0).enabled()
    assert not StrokeRing.through(center,center,1).enabled()
    assert not StrokeRing.through(InkSample(1,-9,30),center,1).enabled()
    assert StrokeRing.through(InkSample(1,-9,30),center,2).enabled()
    var live = LiveInk(InkBrush(10,1))
    live.begin()
    assert live.append(contact)
    var p = ring.project(InkSample(2,20,70,0.7,1),live)
    assert p.x == 50 and p.y == 110 and p.pressure == 0.7 and p.id == 2 and p.time == 1
    assert live.append(p)
    var near = ring.project(InkSample(3,-10.25,29.5,0.2,2),live)
    assert near.x == 50 and near.y == 110 and near.pressure == 0.2
    var across = ring.project(InkSample(3,-40,-10,0.6,2),live)
    assert across.x == 50 and across.y == 110
    assert live.append_prediction(ring.project(InkSample(3,-10,190,0.6,2),live,True))
    assert live.append_prediction(ring.project(InkSample(4,-310,30,0.6,3),live,True))
    assert live.predicted_points[1].x == -110
    # A reversal from the last actual point would be a jump from a prediction.
    assert live.append(ring.project(InkSample(3,210,30,0.6,2),live))
    assert live.points[2].x == 90 and len(live.predictions) == 0
    assert live.append(ring.project(InkSample(1,-10,50,0.9,0),live))
    assert live.points[0].x == 90 and live.points[0].y == 30 and live.points[0].width > 8
    assert live.append(ring.project(InkSample(2,-10,145,0.9,1),live))
    assert live.points[1].x == -10 and live.points[1].y == 130
    assert live.append(ring.project(InkSample(3,-210,30,0.4,2),live))
    assert live.points[2].x == -110
    # Protect the following chord on a late correction.
    assert live.append(ring.project(InkSample(2,90,31,0.3,1),live))
    assert live.points[1].y == 130 and live.points[1].width < 5
    assert not ring.project(InkSample(4,2e12,21),live).valid()
    var total: Float64 = 0
    var start = perf_counter_ns()
    for i in range(1_000_000):
        var q = ring.project(InkSample(i+4,-Float64(i%727)-15,Float64(i%113)),live)
        total += q.x+q.y
    print("Million circular samples ns",perf_counter_ns()-start,"checksum",total)


def main() raises:
    rings()
    var contact = InkSample(1,-130,273,0.25,0.25)
    var move = InkSample(2,370,173,0.75,1.25)
    assert StrokeAxis().project(move).y == 173
    var flat = StrokeAxis.parallel(contact,0)
    assert flat.project(move).x == 370 and flat.project(move).y == 273
    assert not flat.project(InkSample(3,1,2e12)).valid()
    for angle in range(-90,91,180):
        var upright = StrokeAxis.parallel(contact,angle)
        assert upright.project(move).x == -130 and upright.project(move).y == 173
    var diagonal = StrokeAxis.parallel(contact,45)
    var p = diagonal.project(move)
    assert abs(p.x-70) < 1e-10 and abs(p.y-473) < 1e-10
    assert p.pressure == move.pressure and p.id == move.id and p.time == move.time
    var ink = LiveInk(InkBrush(10,0))
    ink.begin()
    assert ink.append(contact)
    assert ink.append_prediction(p)
    assert abs(ink.predicted_points[0].x-70) < 1e-10 and len(ink.predictions) == 1
    assert ink.append(diagonal.project(InkSample(2,100,103,0.5,1)))
    assert len(ink.predictions) == 0
    assert ink.append(diagonal.project(InkSample(3,-300,250,0.5,2)))
    assert ink.points[2].x < contact.x and ink.points[2].y < contact.y
    var previous = ink.points[1].width
    assert ink.append(p)
    assert ink.points[1].width > previous and ink.points[1].y == p.y
    for angle in range(-90,91):
        var line = StrokeAxis.parallel(contact,angle)
        var q = line.project(move)
        assert abs((q.x-contact.x)*line.dy-(q.y-contact.y)*line.dx) < 1e-10
        assert abs((q.x-move.x)*line.dx+(q.y-move.y)*line.dy) < 1e-10
    var center = InkSample(0,170,673)
    var ray = StrokeAxis.toward(contact,center,2)
    var projected = ray.project(move)
    assert abs(projected.x-2) < 1e-10 and abs(projected.y-449) < 1e-10
    assert projected.id == move.id and projected.pressure == move.pressure
    assert ray.project(center).y == center.y
    var beyond = ray.project(InkSample(3,470,1073))
    assert beyond.x == 470 and beyond.y == 1073
    assert not StrokeAxis.toward(center,center,1).enabled
    var near = InkSample(3,170.5,673)
    assert StrokeAxis.toward(near,center,3).project(move).y == move.y
    assert StrokeAxis.toward(near,center,4).project(move).y == center.y
    assert not StrokeAxis.toward(contact,center,0).enabled
    var total: Float64 = 0
    var start = perf_counter_ns()
    for i in range(1_000_000):
        var q = diagonal.project(InkSample(i,Float64(i%727),Float64(i%113)))
        total += q.x+q.y
    print("Million diagonal samples ns",perf_counter_ns()-start,"checksum",total)
