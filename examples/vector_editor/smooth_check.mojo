"""Reproducible synthetic quality, safety, storage and bounded-work checks."""
from std.collections import List
from std.math import sin, cos, sqrt
from std.memory import bitcast
from std.sys import argv, size_of
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from std.python import Python
from std.ffi import external_call
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierKnot, BezierKind, BezierSegment, encode_bezier, decode_bezier, flatten_bezier
from moxi_vector.reduce import reduce_ink, InkReductionOptions
from moxi_vector.curve import fit_ink_curves, InkCurveOptions
from moxi_vector.smooth import SmoothCursor, SmoothOptions, SmoothState, SmoothReject, WidthMode, SmoothedStroke


def fixture(kind: Int, count: Int = 10001) -> List[InkVertex]:
    var points = List[InkVertex]()
    points.reserve(count)
    for i in range(count):
        var t = Float64(i)/Float64(count-1)
        if kind == 8:
            t = Float64(i//3)/Float64((count-1)//3)
        var x = 20+220*t
        var y: Float64 = 128
        var width: Float64 = 3
        if kind == 1:  # circle, coincident endpoints remain an open stroked path
            x = 128+90*cos(t*6.283185307179586)
            y = 128+90*sin(t*6.283185307179586)
        elif kind == 2:
            y += .15*sin(1.7*Float64(i))+.05*sin(.27*Float64(i))
        elif kind == 3:
            y += 45*sin(12*t)+.15*sin(1.7*Float64(i))
        elif kind == 4:  # exact right-angle corner
            x = 20+220*min(t,.5)
            y = 20+220*max(0.0,t-.5)
        elif kind == 5:  # out and back cusp/retrace
            x = 20+440*min(t,1-t)
        elif kind == 6:  # crossing figure eight
            x = 128+90*sin(t*6.283185307179586)
            y = 128+70*sin(t*12.566370614359172)
        elif kind == 7:  # pressure ramp on a smooth centerline
            y += 30*sin(6*t)
            width = 1+5*t
        elif kind == 8:  # duplicate contacts on a circle
            x = 128+90*cos(t*6.283185307179586)
            y = 128+90*sin(t*6.283185307179586)
        elif kind == 9:  # genuine alternating sharp detail
            y += 3.0 if i%2 else -3.0
        elif kind == 10:  # stationary pressure dot
            x = 50
            y = 50
        elif kind == 11 or kind == 12:  # slow / curving long stroke + stylus jitter
            x = Float64(i)*.02
            y = (4*sin(x/100) if kind == 11 else 20*sin(x*.07))+.03*sin(1.7*Float64(i))
        points.append(InkVertex(x,y,width))
    return points^


def distance(a: InkVertex, b: InkVertex) -> Float64:
    return sqrt((a.x-b.x)**2+(a.y-b.y)**2)


def bernstein(s: BezierSegment, t: Float64) -> InkVertex:
    if s.kind == BezierKind.LINE:
        return InkVertex(s.p0.x*(1-t)+s.p3.x*t,s.p0.y*(1-t)+s.p3.y*t,0)
    var u = 1-t
    return InkVertex(u*u*u*s.p0.x+3*u*u*t*s.p1.x+3*u*t*t*s.p2.x+t*t*t*s.p3.x,
                     u*u*u*s.p0.y+3*u*u*t*s.p1.y+3*u*t*t*s.p2.y+t*t*t*s.p3.y,0)


def derivative(s: BezierSegment, t: Float64) -> InkVertex:
    var u = 1-t
    return InkVertex(3*u*u*(s.p1.x-s.p0.x)+6*u*t*(s.p2.x-s.p1.x)+3*t*t*(s.p3.x-s.p2.x),
                     3*u*u*(s.p1.y-s.p0.y)+6*u*t*(s.p2.y-s.p1.y)+3*t*t*(s.p3.y-s.p2.y),0)


def certify(points: List[InkVertex], result: SmoothedStroke) raises -> Float64:
    # Independent Bernstein evaluation and restricted-control hull proof.
    # The paired piecewise parameterization covers the complete curve and
    # original polyline; its maximum bounds both directed distances.
    assert_equal(result.source_indices[0],0)
    assert_equal(result.source_indices[len(result.source_indices)-1],len(points)-1)
    var maximum: Float64 = 0
    for si in range(result.path.segment_count()):
        var s = result.path.segment(si)
        var first = result.source_indices[si]
        var last = result.source_indices[si+1]
        assert_true(last>first)
        assert_equal(bitcast[DType.uint64](s.p0.x),bitcast[DType.uint64](points[first].x))
        assert_equal(bitcast[DType.uint64](s.p0.y),bitcast[DType.uint64](points[first].y))
        assert_equal(bitcast[DType.uint64](s.p3.x),bitcast[DType.uint64](points[last].x))
        assert_equal(bitcast[DType.uint64](s.p3.y),bitcast[DType.uint64](points[last].y))
        var length: Float64 = 0
        for i in range(first,last):
            length += distance(points[i],points[i+1])
        var position: Float64 = 0
        var previous: Float64 = 0
        for i in range(first,last):
            var a = points[i]
            var b = points[i+1]
            var t0 = position/length if length>0 else 0.0
            position += distance(a,b)
            var t1 = position/length if length>0 else 1.0
            if s.kind == BezierKind.LINE:
                var dx = s.p3.x-s.p0.x
                var dy = s.p3.y-s.p0.y
                var squared = dx*dx+dy*dy
                if squared>0:
                    t0 = ((a.x-s.p0.x)*dx+(a.y-s.p0.y)*dy)/squared
                    t1 = ((b.x-s.p0.x)*dx+(b.y-s.p0.y)*dy)/squared
                    assert_true(t0>=previous-1e-12 and t1>=t0-1e-12 and t1<=1+1e-12)
                    previous = t1
                maximum = max(maximum,max(distance(a,bernstein(s,t0)),distance(b,bernstein(s,t1))))
            else:
                var q0 = bernstein(s,t0)
                var q3 = bernstein(s,t1)
                var d0 = derivative(s,t0)
                var d1 = derivative(s,t1)
                var h = (t1-t0)/3
                var q1 = InkVertex(q0.x+h*d0.x,q0.y+h*d0.y,0)
                var q2 = InkVertex(q3.x-h*d1.x,q3.y-h*d1.y,0)
                var l1 = InkVertex(a.x+(b.x-a.x)/3,a.y+(b.y-a.y)/3,0)
                var l2 = InkVertex(a.x+2*(b.x-a.x)/3,a.y+2*(b.y-a.y)/3,0)
                maximum = max(maximum,max(max(distance(q0,a),distance(q1,l1)),max(distance(q2,l2),distance(q3,b))))
                # Also inspect interiors independently of the hull computation.
                for j in range(9):
                    var u = Float64(j)/8
                    var p = InkVertex(a.x+(b.x-a.x)*u,a.y+(b.y-a.y)*u,0)
                    assert_true(distance(p,bernstein(s,t0+(t1-t0)*u))<=result.geometry_bound+1e-8)
    assert_true(maximum<=result.geometry_bound+1e-8)
    assert_true(maximum*result.fit_zoom<=result.error_px+1e-8)
    return maximum


def unchanged(a: List[InkVertex], b: List[InkVertex]) raises:
    assert_equal(len(a),len(b))
    for i in range(len(a)):
        assert_equal(bitcast[DType.uint64](a[i].x),bitcast[DType.uint64](b[i].x))
        assert_equal(bitcast[DType.uint64](a[i].y),bitcast[DType.uint64](b[i].y))
        assert_equal(bitcast[DType.uint64](a[i].width),bitcast[DType.uint64](b[i].width))


def sort(mut values: List[Int]):
    # Heapsort; all sorting stays outside measured intervals.
    var n = len(values)
    for start in range(n//2-1,-1,-1):
        sift(values,start,n)
    for end in range(n-1,0,-1):
        var tmp = values[0]
        values[0] = values[end]
        values[end] = tmp
        sift(values,0,end)


def sift(mut values: List[Int], start: Int, end: Int):
    var root = start
    while 2*root+1<end:
        var child = 2*root+1
        if child+1<end and values[child]<values[child+1]:
            child += 1
        if values[root]>=values[child]:
            break
        var tmp = values[root]
        values[root] = values[child]
        values[child] = tmp
        root = child


def finish(mut cursor: SmoothCursor, points: List[InkVertex]):
    while not cursor.advance(points,max_work=512):
        pass


def remap(indices: List[Int], anchors: List[Int]) -> List[Int]:
    var mapped = List[Int]()
    var next = 0
    for i in range(len(indices)):
        if next<len(anchors) and indices[i] == anchors[next]:
            mapped.append(i)
            next += 1
    return mapped^


def rejection_checks() raises:
    var anchors = List[Int]()
    var points = fixture(7,1001)
    var original = points.copy()
    var strict = SmoothCursor(points,anchors)
    finish(strict,points)
    assert_true(strict.rejection == SmoothReject.VARIABLE_WIDTH)
    var explicit = SmoothCursor(points,anchors,SmoothOptions(width_mode=WidthMode.CENTERLINE_ONLY,centerline_width=4))
    finish(explicit,points)
    assert_true(explicit.state == SmoothState.COMPLETE)
    var result = explicit.take()
    assert_true(result.pressure_discarded)
    assert_equal(result.width,4.0)
    _ = certify(points,result)
    unchanged(original,points)
    points = fixture(10,101)
    var dot = SmoothCursor(points,anchors)
    finish(dot,points)
    assert_true(dot.rejection == SmoothReject.DEGENERATE)
    points = fixture(1,1001)
    var changed = SmoothCursor(points,anchors,revision=7)
    assert_true(not changed.advance(points,revision=7,max_work=0))
    assert_equal(changed.work_total,0)
    assert_true(changed.advance(points,revision=8))
    assert_true(changed.rejection == SmoothReject.SOURCE_CHANGED)
    var cancelled = SmoothCursor(points,anchors)
    _ = cancelled.advance(points,max_work=5)
    cancelled.cancel()
    assert_true(cancelled.advance(points))
    assert_true(cancelled.state == SmoothState.CANCELLED)
    var failed_take = False
    try:
        _ = cancelled.take()
    except:
        failed_take = True
    assert_true(failed_take)
    var capped = SmoothCursor(points,anchors,SmoothOptions(max_total_work=17))
    finish(capped,points)
    assert_true(capped.rejection == SmoothReject.WORK_LIMIT)
    assert_equal(capped.work_total,17)
    var knots = SmoothCursor(points,anchors,SmoothOptions(max_knots=2))
    finish(knots,points)
    assert_true(knots.rejection == SmoothReject.KNOT_LIMIT)
    var stale_complete = SmoothCursor(points,anchors)
    finish(stale_complete,points)
    assert_true(stale_complete.state == SmoothState.COMPLETE)
    _ = stale_complete.advance(points,revision=1)
    assert_true(stale_complete.rejection == SmoothReject.SOURCE_CHANGED)
    points[0].x = Float64(1)/Float64(0)
    var invalid = SmoothCursor(points,anchors)
    finish(invalid,points)
    assert_true(invalid.rejection == SmoothReject.INVALID_POINT)
    var invalid_options = False
    try:
        _ = SmoothCursor(points,anchors,SmoothOptions(zoom=0))
    except:
        invalid_options = True
    assert_true(invalid_options)
    var invalid_cap = False
    try:
        _ = SmoothCursor(points,anchors,SmoothOptions(max_points=1000))
    except:
        invalid_cap = True
    assert_true(invalid_cap)
    anchors.append(5)
    anchors.append(4)
    var invalid_anchors = False
    try:
        _ = SmoothCursor(points,anchors)
    except:
        invalid_anchors = True
    assert_true(invalid_anchors)
    points = fixture(0,2)
    var tiny = SmoothCursor(points,List[Int](),SmoothOptions(min_reduction=1))
    finish(tiny,points)
    assert_true(tiny.state == SmoothState.COMPLETE)
    var tiny_result = tiny.take()
    assert_equal(tiny_result.path.count(),2)
    _ = certify(points,tiny_result)
    points = fixture(1,1001)
    var owner = SmoothCursor(points,List[Int]())
    var copied = points.copy()
    _ = owner.advance(copied)
    assert_true(owner.rejection == SmoothReject.SOURCE_CHANGED)
    var zoomed = SmoothCursor(points,List[Int](),SmoothOptions(zoom=8))
    finish(zoomed,points)
    assert_true(zoomed.state == SmoothState.COMPLETE)
    var zoom_result = zoomed.take()
    _ = certify(points,zoom_result)
    assert_true(zoom_result.valid_at_zoom(8))
    assert_true(not zoom_result.valid_at_zoom(1e6))
    var burst_cap = SmoothCursor(points,List[Int]())
    assert_true(not burst_cap.advance(points,max_work=-1))
    assert_equal(burst_cap.work_total,0)
    _ = burst_cap.advance(points,max_work=1000000000)
    assert_true(burst_cap.work_last<=4096)
    print("SAFETY pressure/revision/cancel/limits/nonfinite/options/anchors PASS")


def adversarial() raises:
    var seed: UInt64 = 0x9536ab02
    var accepted = 0
    var rejected = 0
    var work_max = 0
    for trial in range(96):
        var points = List[InkVertex]()
        var anchors = List[Int]()
        anchors.append(128)
        for i in range(257):
            seed = seed*6364136223846793005+1442695040888963407
            var noise = Float64(seed>>11)/9007199254740992.0-.5
            var t = Float64(i)/256
            var x = 100*t
            var y = 30*sin(t*Float64(2+trial%12))
            if trial%4 == 1:
                x = 60*sin(t*6.283185307179586)
            elif trial%4 == 2:
                y = 30*abs(2*t-1)
            elif trial%4 == 3 and i%3 == 0 and i>0:
                x = points[i-1].x
                y = points[i-1].y
            y += noise*(.1 if trial%3 else 1.5)
            if trial>=80:
                x += 1e9
                y -= 1e9
            points.append(InkVertex(x,y,2))
        var original = points.copy()
        var cursor = SmoothCursor(points,anchors,SmoothOptions(max_knots=128,max_total_work=1000000,
                                   error_px=.05 if trial%2 else .5,min_reduction=2))
        while not cursor.advance(points,max_work=31):
            assert_true(cursor.work_last<=31)
        work_max = max(work_max,cursor.work_total)
        unchanged(points,original)
        if cursor.state == SmoothState.COMPLETE:
            accepted += 1
            var result = cursor.take()
            _ = certify(points,result)
            var found = False
            for index in result.source_indices:
                found = found or index == 128
            assert_true(found)
        else:
            rejected += 1
            assert_true(cursor.rejection == SmoothReject.NOT_USEFUL
                        or cursor.rejection == SmoothReject.KNOT_LIMIT
                        or cursor.rejection == SmoothReject.WORK_LIMIT)
    assert_true(accepted>0 and rejected>0)
    print("ADVERSARIAL fixtures",96,"accepted",accepted,"rejected",rejected,"max_work",work_max,"PASS")


def export_fixture(kind: Int, points: List[InkVertex], result: SmoothedStroke) raises:
    var builtins = Python.import_module("builtins")
    var json = Python.import_module("json")
    var source = builtins.list()
    var knots = builtins.list()
    for p in points:
        var row = builtins.list()
        row.append(p.x)
        row.append(p.y)
        row.append(p.width)
        source.append(row)
    for knot in result.path._knots:
        var row = builtins.list()
        row.append(knot.x)
        row.append(knot.y)
        row.append(knot.in_x)
        row.append(knot.in_y)
        row.append(knot.out_x)
        row.append(knot.out_y)
        row.append(Int(knot.outgoing.value))
        knots.append(row)
    var data = builtins.dict(source=source,knots=knots,bound=result.geometry_bound)
    var file = builtins.open("fixture-"+String(kind)+".json","w")
    _ = json.dump(data,file)
    _ = file.close()


def comparisons(export: Bool) raises:
    for kind in range(10):
        if kind == 7:
            continue
        var points = fixture(kind)
        var original = points.copy()
        var anchors = List[Int]()
        if kind == 6:
            anchors.append(5000)  # keep an authored crossing landmark exactly
        var start = perf_counter_ns()
        var direct = fit_ink_curves(points,anchors,InkCurveOptions(error_px=.5,max_window=128))
        var direct_us = (perf_counter_ns()-start)//1000
        var baseline_start = perf_counter_ns()
        var reduced = reduce_ink(points,anchors,InkReductionOptions(geometry_error=.25,max_window=256))
        var after = fit_ink_curves(reduced.points,remap(reduced.source_indices,anchors),InkCurveOptions(error_px=.25,max_window=128))
        var baseline_us = (perf_counter_ns()-baseline_start)//1000
        var tuned_reduced = reduce_ink(points,anchors,InkReductionOptions(geometry_error=.25,max_window=256,corner_cosine=-1))
        var tuned = fit_ink_curves(tuned_reduced.points,remap(tuned_reduced.source_indices,anchors),InkCurveOptions(error_px=.25,max_window=128,corner_cosine=-1))
        var cursor = SmoothCursor(points,anchors)
        var memory = cursor.retained_bytes()
        start = perf_counter_ns()
        finish(cursor,points)
        var elapsed = (perf_counter_ns()-start)//1000
        unchanged(original,points)
        if cursor.state != SmoothState.COMPLETE:
            assert_equal(kind,9)
            print("QUALITY",kind,"direct",len(direct.spans)+1,"reduce-fit",len(after.spans)+1,
                  "tuned",len(tuned.spans)+1,
                  "reject",cursor.rejection.value,"work",cursor.work_total,"us",elapsed)
            continue
        var result = cursor.take()
        assert_true(not result.path.closed)
        assert_equal(result.retained_bytes(),result.path.count()*(size_of[BezierKnot]()+size_of[Int]()))
        var measured = certify(points,result)
        assert_true(result.valid_at_zoom(1))
        assert_true(not result.pressure_discarded and result.width == 3)
        if kind == 0 or kind == 5:
            assert_equal(result.path.count(),2 if kind == 0 else 3)
        if kind == 4:
            assert_equal(result.path.count(),3)
            assert_equal(result.source_indices[1],5000)
        if kind == 6:
            var found = False
            for index in result.source_indices:
                found = found or index == 5000
            assert_true(found)
        var frame = encode_bezier(result.path)
        var restored = decode_bezier(frame,max_knots=4096)
        var frame_again = encode_bezier(restored)
        assert_equal(len(frame),len(frame_again))
        for j in range(len(frame)):
            assert_equal(frame[j],frame_again[j])
        var node = restored.knot(1)
        node.x += .125
        restored.set_knot(1,node)
        assert_equal(restored.knot(1).x,result.path.knot(1).x+.125)
        unchanged(original,points)
        var rendered = flatten_bezier(result.path,error_px=.05,width=result.width)
        print("QUALITY",kind,"direct",len(direct.spans)+1,"reduce-fit",len(after.spans)+1,
              "tuned",len(tuned.spans)+1,
              "knots",result.path.count(),"cubics",result.cubic_count,"bound",result.geometry_bound,
              "verified",measured,"us",elapsed,"direct_us",direct_us,"reduce_us",baseline_us,
              "work",result.work_total,"cursor_B",memory,"frame_B",len(frame),"render_pts",len(rendered))
        if export and (kind == 1 or kind == 3 or kind == 4 or kind == 5 or kind == 6):
            export_fixture(kind,points,result)
        result.path.set_knot(1,result.path.knot(1))
        assert_true(not result.valid_at_zoom(1))


def stress(kind: Int) raises:
    var points = fixture(kind,600000)
    var anchors = List[Int]()
    var start = perf_counter_ns()
    var direct_knots = -1
    try:
        var direct = fit_ink_curves(points,anchors,InkCurveOptions(error_px=.5,max_window=128))
        direct_knots = len(direct.spans)+1
    except:
        pass  # Existing conservative local features can exceed its 100k cap.
    var direct_us = (perf_counter_ns()-start)//1000
    var cursor = SmoothCursor(points,anchors)
    var memory = cursor.retained_bytes()
    var bursts = List[Int]()
    bursts.reserve(64000)
    var cpu_bursts = List[Int]()
    cpu_bursts.reserve(64000)
    var elapsed: Int = 0
    var cpu_elapsed: Int = 0
    while cursor.state == SmoothState.RUNNING:
        start = perf_counter_ns()
        var cpu_start = external_call["clock",Int]()
        _ = cursor.advance(points,max_work=512)
        var cpu_duration = external_call["clock",Int]()-cpu_start
        var duration = Int(perf_counter_ns()-start)
        elapsed += duration
        cpu_elapsed += cpu_duration
        bursts.append(duration)
        cpu_bursts.append(cpu_duration)
        assert_true(cursor.work_last<=512)
    sort(bursts)
    sort(cpu_bursts)
    assert_true(cursor.state == SmoothState.COMPLETE)
    var result = cursor.take()
    _ = certify(points,result)
    print("STRESS kind",kind,"points",len(points),"direct_knots",direct_knots,"knots",result.path.count(),"cubics",result.cubic_count,
          "direct_us",direct_us,"us",elapsed//1000,"work",result.work_total,"burst_count",len(bursts),
          "burst_median_ns",bursts[len(bursts)//2],"burst_p95_ns",bursts[len(bursts)*95//100],
          "burst_max_ns",bursts[len(bursts)-1],"cursor_B",memory,"bound",result.geometry_bound)
    print("STRESS_CPU kind",kind,"total_us",cpu_elapsed,"median_us",cpu_bursts[len(cpu_bursts)//2],
          "p95_us",cpu_bursts[len(cpu_bursts)*95//100],"max_us",cpu_bursts[len(cpu_bursts)-1])
    assert_equal(result.retained_bytes(),result.path.count()*(size_of[BezierKnot]()+size_of[Int]()))
    print("STRESS compact_result_B",result.retained_bytes(),"source_vertex_B",len(points)*24)


def tolerance_sweep() raises:
    for kind in range(1,4,2):
        var points = fixture(kind,5001)
        for level in range(4):
            var error = .05 if level == 0 else .125 if level == 1 else .5 if level == 2 else 1.0
            var cursor = SmoothCursor(points,List[Int](),SmoothOptions(error_px=error,max_total_work=4000000))
            finish(cursor,points)
            if cursor.state == SmoothState.COMPLETE:
                var result = cursor.take()
                _ = certify(points,result)
                print("TOLERANCE fixture",kind,"error_px",error,"knots",result.path.count(),"bound",result.geometry_bound)
            else:
                print("TOLERANCE fixture",kind,"error_px",error,"reject",cursor.rejection.value,"work",cursor.work_total)


def main() raises:
    rejection_checks()
    adversarial()
    comparisons(len(argv())>1 and argv()[1] == "--export")
    tolerance_sweep()
    stress(11)
    stress(12)
    print("SMOOTH_CHECK PASS")
