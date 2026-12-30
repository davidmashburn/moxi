"""Error-gated postcommit retention experiment; no source mutation."""
from std.collections import List
from std.math import sin, cos, sqrt
from std.sys import size_of
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.reduce import InkReductionOptions, ReducedInk, reduce_ink


def verify(source: List[InkVertex], reduced: ReducedInk,
           anchors: List[Int], options: InkReductionOptions) raises:
    var n = len(source)
    assert_equal(reduced.source_count, n)
    assert_equal(len(reduced.points), len(reduced.source_indices))
    assert_true(reduced.max_candidate_span <= options.max_window)
    assert_true(reduced.distance_checks <= 2*n*options.max_window)
    assert_true(reduced.candidate_tests <= max(0, n-1)*10)
    if n == 0:
        assert_equal(len(reduced.points), 0)
        return
    assert_equal(reduced.source_indices[0], 0)
    assert_equal(reduced.source_indices[len(reduced.points)-1], n-1)
    var kept = List[Bool](length=n, fill=False)
    for index in reduced.source_indices:
        assert_true(index >= 0 and index < n)
        kept[index] = True
    for anchor in anchors:
        assert_true(kept[anchor])
    # Independent point-to-finite-segment distance and interpolated-width oracle.
    for segment in range(len(reduced.points)-1):
        var lo = reduced.source_indices[segment]
        var hi = reduced.source_indices[segment+1]
        assert_true(hi > lo and hi-lo <= options.max_window)
        var a = reduced.points[segment]
        var b = reduced.points[segment+1]
        assert_equal(a.x, source[lo].x)
        assert_equal(a.y, source[lo].y)
        assert_equal(a.width, source[lo].width)
        var distance = (b.x-a.x)*(b.x-a.x)+(b.y-a.y)*(b.y-a.y)
        var previous_t: Float64 = 0
        for index in range(lo+1, hi):
            assert_true(distance > 0)
            var p = source[index]
            var t = ((p.x-a.x)*(b.x-a.x)+(p.y-a.y)*(b.y-a.y))/distance
            assert_true(t >= previous_t-1e-12 and t <= 1+1e-12)
            t = min(1.0, max(0.0, t))
            previous_t = t
            var x = a.x*(1-t)+b.x*t
            var y = a.y*(1-t)+b.y*t
            var error = sqrt((p.x-x)*(p.x-x)+(p.y-y)*(p.y-y))
            assert_true(error <= options.geometry_error+1e-8)
            assert_true(abs(p.width-(a.width*(1-t)+b.width*t)) <= options.width_error+1e-8)
    for i in range(1, n-1):
        var dw0 = source[i].width-source[i-1].width
        var dw1 = source[i+1].width-source[i].width
        if ((dw0 > 0 and dw1 <= 0) or (dw0 < 0 and dw1 >= 0)
                or (dw0 == 0 and dw1 != 0)):
            assert_true(kept[i])


@fieldwise_init
struct Fixture(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime DOT = Self(0)
    comptime ZIGZAG = Self(1)
    comptime TAPER = Self(2)
    comptime LOOP = Self(3)
    comptime REVERSAL = Self(4)
    comptime STRAIGHT = Self(5)
    comptime NOISY_GEOMETRY = Self(6)
    comptime NOISY_PRESSURE = Self(7)
    comptime ADVERSARIAL = Self(8)


def fixture(kind: Fixture, count: Int) -> List[InkVertex]:
    var points = List[InkVertex]()
    points.reserve(count)
    for i in range(count):
        var x = Float64(i)
        var y: Float64 = 0
        var width: Float64 = 6
        if kind == Fixture.ZIGZAG:
            y = Float64(i%2)*10
        elif kind == Fixture.TAPER:
            width = 0.5+10*Float64(i)/Float64(max(1, count-1))
        elif kind == Fixture.LOOP:
            var angle = Float64(i)*6.283185307179586/Float64(max(1, count-1))
            x = 100*cos(angle)
            y = 100*sin(angle)
        elif kind == Fixture.REVERSAL:
            if i >= count//2:
                x = Float64(count-i)
        elif kind == Fixture.NOISY_GEOMETRY:
            y = sin(Float64(i)*0.37)*0.2
        elif kind == Fixture.NOISY_PRESSURE:
            width += sin(Float64(i)*2.1)*0.02
        elif kind == Fixture.ADVERSARIAL:
            if i%64 == 63:
                y = 0.01
        points.append(InkVertex(x, y, width))
    return points^


def run_case(name: String, kind: Fixture, count: Int, window: Int = 64,
             geometry_error: Float64 = 0.5, width_error: Float64 = 0.1) raises:
    var source = fixture(kind, count)
    var anchors = List[Int]()
    if count > 100:
        anchors.append(count//3)
    var options = InkReductionOptions(geometry_error, width_error, window)
    var before = perf_counter_ns()
    var full = source.copy()
    var copy_elapsed = perf_counter_ns()-before
    before = perf_counter_ns()
    var reduced = reduce_ink(source, anchors, options)
    var elapsed = perf_counter_ns()-before
    verify(full, reduced, anchors, options)
    assert_equal(len(source), count)
    # Report both logical payload and allocated capacity; neither is process RSS.
    var source_bytes = count*size_of[InkVertex]()
    var reduced_bytes = len(reduced.points)*(size_of[InkVertex]()+size_of[Int]())
    print(name, " n=", count, " kept=", len(reduced.points), " mandatory=", reduced.mandatory_count,
          " copy_us=", Float64(copy_elapsed)/1000, " reduce_us=", Float64(elapsed)/1000,
          " source_bytes=", source_bytes, " reduced_payload_bytes=", reduced_bytes,
          " reduced_capacity_bytes=", reduced.retained_bytes(),
          " scratch_mask_bytes=", reduced.scratch_mask_bytes, " useful=", reduced.useful(),
          " checks=", reduced.distance_checks,
          " candidates=", reduced.candidate_tests, " max_geometry_error=", reduced.max_geometry_error,
          " max_width_error=", reduced.max_width_error)
    if kind == Fixture.ZIGZAG:
        assert_equal(len(reduced.points), count)
        assert_true(not reduced.useful())
    elif kind == Fixture.STRAIGHT or kind == Fixture.TAPER:
        assert_true(len(reduced.points) < count//10)
    if kind == Fixture.REVERSAL:
        var found = False
        for index in reduced.source_indices:
            found = found or index == count//2
        assert_true(found)


def check_gates() raises:
    var points = List[InkVertex]()
    var anchors = List[Int]()
    var options = InkReductionOptions(0, 0)
    var empty = reduce_ink(points, anchors, options)
    verify(points, empty, anchors, options)
    # A gently bent point exceeds a strict geometry gate without a 30deg corner.
    points.append(InkVertex(0, 0, 2))
    points.append(InkVertex(10, 1, 2))
    points.append(InkVertex(20, 0, 2))
    var exact = reduce_ink(points, anchors, options)
    assert_equal(len(exact.points), 3)
    var loose = reduce_ink(points, anchors, InkReductionOptions(2, 0))
    assert_equal(len(loose.points), 2)
    # Monotone nonlinear pressure must obey width error, even without extrema.
    points[1] = InkVertex(10, 0, 3)
    points[2] = InkVertex(20, 0, 6)
    var pressure = reduce_ink(points, anchors, InkReductionOptions(1, 0.1))
    assert_equal(len(pressure.points), 3)
    anchors.append(1)
    var anchored = reduce_ink(points, anchors, InkReductionOptions(100, 100))
    assert_equal(len(anchored.points), 3)
    points[1] = InkVertex(10, 0, 4)
    points[2] = InkVertex(20, 0, 2)
    anchors.clear()
    var extremum = reduce_ink(points, anchors, InkReductionOptions(100, 100))
    assert_equal(len(extremum.points), 3)
    # Flat peak edges are retained, as are their exact source indices.
    points.append(InkVertex(30, 0, 2))
    points[1].width = 4
    points[2].width = 4
    var plateau = reduce_ink(points, anchors, InkReductionOptions(100, 100))
    assert_equal(len(plateau.points), 4)
    # Source remains untouched by every derived representation.
    assert_equal(len(points), 4)
    assert_equal(points[1].width, Float64(4))
    print("PASS empty, strict and loose geometry/width gates, user anchors, width extrema and plateau edges")
    var rejected = False
    try:
        _ = reduce_ink(points, anchors, InkReductionOptions(-1, 0))
    except:
        rejected = True
    assert_true(rejected)
    rejected = False
    try:
        _ = reduce_ink(points, anchors, InkReductionOptions(1, 1, 257))
    except:
        rejected = True
    assert_true(rejected)
    anchors.append(2)
    anchors.append(1)
    rejected = False
    try:
        _ = reduce_ink(points, anchors)
    except:
        rejected = True
    assert_true(rejected)
    print("PASS invalid tolerances/window and unsorted anchors rejected")


def main() raises:
    check_gates()
    run_case("dot", Fixture.DOT, 1)
    run_case("zigzag", Fixture.ZIGZAG, 4000)
    run_case("taper", Fixture.TAPER, 4000)
    run_case("loop", Fixture.LOOP, 4000)
    run_case("reversal", Fixture.REVERSAL, 4000)
    run_case("straight", Fixture.STRAIGHT, 4000)
    run_case("geometry_noise", Fixture.NOISY_GEOMETRY, 4000)
    run_case("pressure_noise", Fixture.NOISY_PRESSURE, 4000)
    run_case("strict_geometry", Fixture.NOISY_GEOMETRY, 4000, 256, 0)
    run_case("adversarial_window16", Fixture.ADVERSARIAL, 4000, 16, 0.0001)
    run_case("adversarial_window64", Fixture.ADVERSARIAL, 4000, 64, 0.0001)
    run_case("adversarial_window256", Fixture.ADVERSARIAL, 4000, 256, 0.0001)
    for _ in range(3):
        run_case("long_straight", Fixture.STRAIGHT, 100000)
    run_case("long_loop_window1", Fixture.LOOP, 100000, 1)
    run_case("long_strict_worst", Fixture.NOISY_GEOMETRY, 100000, 256, 0)
