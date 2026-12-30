"""Drawing constraints preserve the input stream and require no artwork lookup."""
from std.time import perf_counter_ns
from moxi_vector.ink import InkSample, InkBrush, LiveInk
from moxi_vector.symmetry import Mirror
from moxi_vector.widths import WIDTH_LIMIT
from moxi_vector.ring_detail import RingDetail
from moxi_vector.stroke_ring import StrokeRing, RingShape
from moxi_vector.stroke_axis import Bearing, Perspective, StrokeAxis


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


def ovals() raises:
    var center = InkSample(0,15,-20)
    var shape = RingShape(50)
    var contact = InkSample(1,115,-20,0.3)
    var ring = StrokeRing.through(contact,center,1,shape)
    var live = LiveInk()
    live.begin()
    assert live.append(contact)
    assert ring.radius == 100
    var end = ring.project(InkSample(2,15,140,0.6),live)
    assert end.x == 15 and end.y == 30 and end.pressure == 0.6
    assert not StrokeRing.through(InkSample(1,15,-19),center,1,shape).enabled()
    assert StrokeRing.through(InkSample(1,15,-19),center,2,shape).radius == 2
    assert RingShape(10).ratio == 0.25 and RingShape(110).ratio == 1
    for angle in range(-90,91,15):
        for orientation in range(2):
            for ratio in range(25,101,25):
                var s = RingShape(ratio,orientation == 1,angle)
                for size in range(10,1011,500):
                    var r = Float64(size)
                    var a = InkSample(1,center.x+r*s.c,center.y+r*s.s)
                    var guide = StrokeRing.through(a,center,3,s)
                    assert abs(r-guide.radius) < 1e-9
                    live.begin()
                    assert live.append(a)
                    # Independent 3:4:5 triangle in the ellipse frame.
                    var b = guide.project(InkSample(2,center.x+6*s.c-8*s.s*s.ratio,
                                                  center.y+6*s.s+8*s.c*s.ratio),live)
                    var u = (b.x-center.x)*s.c+(b.y-center.y)*s.s
                    var v = (b.y-center.y)*s.c-(b.x-center.x)*s.s
                    assert abs(u-r*0.6) < 1e-9 and abs(v-r*0.8*s.ratio) < 1e-9
                    assert live.append(b)
                    var c = guide.project(InkSample(3,center.x-8*s.c-6*s.s*s.ratio,
                                                     center.y-8*s.s+6*s.c*s.ratio),live)
                    assert abs(c.x-(center.x-0.8*r*s.c-0.6*r*s.s*s.ratio)) < 1e-9
                    assert abs(c.y-(center.y-0.8*r*s.s+0.6*r*s.c*s.ratio)) < 1e-9
    live.begin()
    assert live.append(contact)
    ring = StrokeRing.through(contact,center,1,RingShape(40,False,30))
    var total: Float64 = 0
    var start = perf_counter_ns()
    for i in range(1_000_000):
        var q = ring.project(InkSample(i+2,Float64(i%727)+35,-Float64(i%113)),live)
        total += q.x+q.y
    print("Million oval samples ns",perf_counter_ns()-start,"checksum",total)


def refinement() raises:
    var detail = RingDetail()
    var center = InkSample(0,0,0)
    var contact = InkSample(1,140,0,0.2)
    var ring = StrokeRing.through(contact,center,1)
    var ink = LiveInk(InkBrush(10,1))
    ink.begin()
    assert ink.append(contact)
    assert ink.append_prediction(InkSample(2,0,140,0.8))
    assert not detail.refresh(ring,ink,17)
    assert detail.actual == 0
    assert not len(detail.collect(ink,0,1))
    assert len(detail.collect(ink,0,1,True)) == 17
    assert ink.append(InkSample(2,0,-140,0.8))
    assert not detail.refresh(ring,ink,17)
    var arc = detail.collect(ink,0,2,True)
    assert len(arc) == 17 and len(ink.samples) == 2 and len(ink.quads) == 1
    assert arc[0].x == 140 and arc[16].y == -140 and arc[8].y < 0
    for i in range(1,len(arc)):
        var p = arc[i-1]
        var q = arc[i]
        assert abs(q.width-(arc[0].width+(arc[16].width-arc[0].width)*Float64(i)/16)) < 1e-8
        assert 140-ring.shape.distance((p.x+q.x)/2,(p.y+q.y)/2) < 0.25
    # Replacing the second sample changes both direction and width.
    assert ink.append(InkSample(2,0,140,0.6))
    assert not detail.refresh(ring,ink,17)
    arc = detail.collect(ink,0,2)
    assert arc[8].y > 0 and abs(arc[8].width-ink.brush.pressure_width(0.4)) < 1e-8
    assert ink.append(InkSample(3,0,140))
    assert detail.refresh(ring,ink,17)
    assert not len(detail.collect(ink,0,3)) and len(ink.points) == 3
    detail.reset()
    assert not detail.refresh(ring,ink,17)
    assert detail.actual == 0  # one short, never omit a real endpoint
    assert ink.append(InkSample(4,140,0))
    assert not detail.refresh(ring,ink,34)
    arc = detail.collect(ink,0,4)
    assert len(arc) == 34 and arc[16].y == 140 and arc[17].y == 140 and arc[33].x == 140
    assert not len(detail.collect(ink,1,3))
    assert len(detail.collect(ink,1,4)) == 18
    var shape = RingShape(25,True,37)
    contact = InkSample(1,100*shape.c,100*shape.s)
    ring = StrokeRing.through(contact,center,2,shape)
    ink.begin()
    detail.reset()
    assert ink.append(contact)
    assert ink.append(InkSample(2,-25*shape.s,25*shape.c))
    assert not detail.refresh(ring,ink,4096)
    arc = detail.collect(ink,0,2)
    assert len(arc) == 17
    for i in range(1,len(arc)):
        var p = arc[i-1]
        var q = arc[i]
        assert abs(shape.distance(q.x,q.y)-100) < 1e-9
        assert 2*(100-shape.distance((p.x+q.x)/2,(p.y+q.y)/2)) < 0.25
    # Fill the budget across several stable prefix chunks.
    for i in range(2,600):
        var x = contact.x if i%2 == 0 else -25*shape.s
        var y = contact.y if i%2 == 0 else 25*shape.c
        assert ink.append(InkSample(i+1,x,y))
        if i%8 == 0:
            assert not detail.refresh(ring,ink,4096)
    assert not detail.refresh(ring,ink,4096)
    assert detail.actual == RingDetail.CAPACITY//15*15
    assert len(detail.collect(ink,0,257)) == 257+detail.actual
    assert not len(detail.collect(ink,256,600))
    # Reserve every sample at both the paired-sector and tapered width limits.
    for mode in range(2):
        var limit = Mirror.radial(8,True).source_limit() if mode == 0 else WIDTH_LIMIT-2
        ink.begin()
        detail.reset()
        assert ink.append(contact)
        for i in range(1,limit-15):
            assert ink.append(InkSample(i+1,-25*shape.s,25*shape.c))
        assert not detail.refresh(ring,ink,limit)
        assert detail.actual == 15 and len(detail.collect(ink,0,len(ink.points))) == limit
        assert ink.append(InkSample(limit-14,-25*shape.s,25*shape.c))
        assert detail.refresh(ring,ink,limit)
        assert detail.actual == 0 and len(ink.samples) == limit-14
        assert not detail.refresh(ring,ink,limit)
        assert not len(detail.collect(ink,0,len(ink.points)))
    # Compare incremental output and a single refresh after an old correction.
    ink.begin()
    detail.reset()
    for i in range(600):
        var x = contact.x if (i//32)%2 == 0 else -25*shape.s
        var y = contact.y if (i//32)%2 == 0 else 25*shape.c
        assert ink.append(InkSample(i+1,x,y))
        if i%8 == 0:
            assert not detail.refresh(ring,ink,4096)
    assert not detail.refresh(ring,ink,4096)
    var correction = ink.samples[600-LiveInk.CORRECTION_WINDOW]
    correction.pressure = 0.3
    correction.x = -25*shape.s
    correction.y = 25*shape.c
    assert ink.append(correction)
    assert not detail.refresh(ring,ink,4096)
    var batch = RingDetail()
    assert not batch.refresh(ring,ink,4096)
    var whole = batch.collect(ink,0,600)
    arc = detail.collect(ink,0,600)
    assert len(arc) == len(whole)
    for i in range(len(arc)):
        assert arc[i].x == whole[i].x and arc[i].y == whole[i].y and arc[i].width == whole[i].width
    ink.begin()
    detail.reset()
    ring = StrokeRing.through(InkSample(1,140,0),center,1)
    for i in range(4096):
        assert ink.append(ring.project(InkSample(i+1,140,Float64(i%2)),ink))
    assert not detail.refresh(ring,ink,8192)
    assert not len(detail.collect(ink,0,4096))
    var start = perf_counter_ns()
    var total = 0
    for _ in range(10_000):
        total += Int(detail.refresh(ring,ink,8192))+detail.actual
    print("Dense 4096-point arc, 10000 tail refreshes ns",perf_counter_ns()-start,"extras",total)
    assert total == 0


def perspective() raises:
    var pair = Perspective(1024,652)
    assert pair.left == 256 and pair.right == 768 and pair.horizon == 326
    var p = InkSample(7,500,200,0.35,1.125)
    var sample = InkSample(8,660,500,0.8,1.250)
    var left = pair.axis(p,1)
    var draft = pair.moved(InkSample(1,900,10),2)
    assert draft.left == 756 and draft.right == 768 and draft.horizon == 10
    assert pair.left == 256 and pair.horizon == 326
    pair = pair.moved(InkSample(1,-150,180),1)
    assert pair.left == -150 and pair.focus(Bearing.RIGHT).y == 180
    assert not pair.axis(pair.focus(Bearing.LEFT),1).enabled
    pair.bearing = Bearing.RIGHT
    pair = pair.moved(InkSample(2,1290,-12),1)
    assert pair.right == 1290 and pair.focus(Bearing.LEFT).y == -12
    assert pair.moved(InkSample(2,-999,5),0.5).right == -102
    assert pair.moved(InkSample(2,2e12,0),1).horizon == -12
    var q = pair.axis(p,2).project(sample)
    assert abs((q.x-p.x)*(-12-p.y)-(q.y-p.y)*(1290-p.x)) < 1e-8
    assert q.id == 8 and q.pressure == 0.8 and q.time == 1.250
    pair.bearing = Bearing.UP
    assert pair.moved(p,1).right == 1290
    var upright = pair.axis(p,1)
    assert upright.project(sample).x == 500 and upright.project(sample).y == 500
    # The original bearing is independent of later moves and switches.
    q = left.project(sample)
    assert abs((q.x-p.x)*(326-p.y)-(q.y-p.y)*(256-p.x)) < 1e-8
    var ink = LiveInk(InkBrush(10,0))
    ink.begin()
    assert ink.append(p)
    assert ink.append_prediction(q)
    assert ink.append(upright.project(sample))
    assert len(ink.samples) == 2 and ink.samples[1].x == 500


def third_point() raises:
    var view = Perspective(1024,652)
    view.verticals(True)
    assert view.three_point and not view.parallel_up() and view.bearing == Bearing.UP
    var target = view.focus(Bearing.UP)
    assert target.x == 512 and target.y == 163
    assert not view.axis(target,1).enabled
    var start = InkSample(1,300,340,0.07,1)
    var end = InkSample(2,500,200,0.88,2)
    var frozen = view.axis(start,1)
    var draft = view.moved(InkSample(1,712,326),2)
    assert draft.third_x == 712 and draft.third_y == 314
    assert draft.moved(InkSample(1,712,325),0.25).third_y == 314
    assert view.third_x == 512 and view.third_y == 163
    view = view.moved(InkSample(1,800,327),1)
    assert view.third_y == 350 and view.horizon == 326
    view = view.moved(InkSample(1,800,804),1)
    assert view.third_y == 804 and view.third_x == 800
    var q = view.axis(start,1).project(end)
    assert abs((q.x-300)*464-(q.y-340)*500) < 1e-8
    assert q.pressure == 0.88 and q.id == 2 and q.time == 2
    var prediction = frozen.project(end)
    assert abs((prediction.x-300)*177+(prediction.y-340)*212) < 1e-8
    view.bearing = Bearing.LEFT
    view = view.moved(InkSample(1,-50,804),1)
    assert view.horizon == 780 and view.third_y == 804
    view = view.moved(InkSample(1,-50,805),1)
    assert view.horizon == 828 and view.third_y == 804
    view.verticals(False)
    assert view.parallel_up() and view.axis(start,1).project(end).x == start.x
    view.bearing = Bearing.RIGHT
    view = view.moved(InkSample(1,912,804),1)
    assert view.horizon == 804
    view.verticals(True)
    assert view.third_x == 800 and view.third_y == 780 and view.horizon == 804
    assert view.left == -50 and view.right == 912
    assert view.moved(InkSample(1,0,2e12),1).third_y == 780
    assert view.moved(InkSample(1,0,10),0).third_y == 780


def main() raises:
    third_point()
    perspective()
    rings()
    refinement()
    ovals()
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
