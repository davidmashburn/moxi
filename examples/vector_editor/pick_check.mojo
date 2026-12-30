"""Deterministic pressure picking checks and bounded-index comparison.

Run: mojo run -I src examples/vector_editor/pick_check.mojo
No host, UI, filesystem scratch, or document copy is used.
"""
from std.collections import List
from std.sys import size_of
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark
from moxi_vector.pick import InkSweep, PickIndex, stroke_hit


@fieldwise_init
struct Hits(ImplicitlyCopyable):
    var count: Int
    var checksum: Int
    var topmost: Int
    var exact_checks: Int


def _accept(mut hits: Hits, slot: Int):
    hits.count += 1
    hits.checksum += (slot+1)*(slot+1)
    hits.topmost = max(hits.topmost, slot)


def brute(marks: List[Mark], alive: List[Bool], sweep: InkSweep) -> Hits:
    var hits = Hits(0, 0, -1, 0)
    for slot in range(len(marks)):
        if alive[slot]:
            hits.exact_checks += 1
            if stroke_hit(marks[slot].points, sweep):
                _accept(hits, slot)
    return hits


def indexed(marks: List[Mark], alive: List[Bool], mut index: PickIndex,
            sweep: InkSweep) -> Hits:
    var hits = Hits(0, 0, -1, 0)
    var candidates = index.query(sweep)
    for slot in candidates.slots:
        # A production caller resolves stable IDs / skips missing marks here.
        if slot < len(marks) and alive[slot]:
            hits.exact_checks += 1
            if stroke_hit(marks[slot].points, sweep):
                _accept(hits, slot)
    for slot in range(candidates.fallback_first, len(marks)):
        if alive[slot]:
            hits.exact_checks += 1
            if stroke_hit(marks[slot].points, sweep):
                _accept(hits, slot)
    return hits


def topmost(marks: List[Mark], alive: List[Bool], mut index: PickIndex,
            sweep: InkSweep) -> Int:
    var candidates = index.query(sweep)
    # Suffix is later in paint order than every cached slot.
    for reverse in range(len(marks)-candidates.fallback_first):
        var slot = len(marks)-reverse-1
        if alive[slot] and stroke_hit(marks[slot].points, sweep):
            return slot
    var best = -1
    for slot in candidates.slots:
        if slot > best and slot < len(marks) and alive[slot] and stroke_hit(marks[slot].points, sweep):
            best = slot
    return best


def brute_topmost(marks: List[Mark], alive: List[Bool], sweep: InkSweep) -> Int:
    for reverse in range(len(marks)):
        var slot = len(marks)-reverse-1
        if alive[slot] and stroke_hit(marks[slot].points, sweep):
            return slot
    return -1


def equal_hits(a: Hits, b: Hits) raises:
    assert_equal(a.count, b.count)
    assert_equal(a.checksum, b.checksum)
    assert_equal(a.topmost, b.topmost)


def geometry_checks() raises:
    var p = List[InkVertex]()
    var tap = InkSweep(50, 3, 50, 3, 0)
    assert_true(not stroke_hit(p, tap))
    p.append(InkVertex(0, 0, 2))
    p.append(InkVertex(100, 0, 10))
    assert_true(stroke_hit(p, tap))  # Analytic tapered strip boundary.
    assert_true(not stroke_hit(p, InkSweep(50, 3.01, 50, 3.01, 0)))
    assert_true(stroke_hit(p, InkSweep(50, 3.1, 50, 3.1, 0.11)))
    assert_true(stroke_hit(p, InkSweep(105, 0, 105, 0, 0)))
    assert_true(not stroke_hit(p, InkSweep(105.01, 0, 105.01, 0, 0)))
    assert_true(not stroke_hit(p, InkSweep(50, -100, 50, -100, 1)))
    assert_true(not stroke_hit(p, InkSweep(50, 100, 50, 100, 1)))
    assert_true(stroke_hit(p, InkSweep(50, -100, 50, 100, 1)))
    assert_true(stroke_hit(p, InkSweep(50, 100, 50, -100, 0)))
    assert_true(not stroke_hit(p, InkSweep(50, 100, 50, -100, -1)))
    assert_true(not stroke_hit(p, InkSweep(1e13, 0, 0, 0, 1)))
    p = List[InkVertex]()
    p.append(InkVertex(-64, -64, 0))
    p.append(InkVertex(-64, -64, 12))
    assert_true(stroke_hit(p, InkSweep(-70, -64, -70, -64, 0)))
    assert_true(not stroke_hit(p, InkSweep(-70.01, -64, -70.01, -64, 0)))
    p = List[InkVertex]()
    p.append(InkVertex(0, 0, 0))
    p.append(InkVertex(100, 0, 0))
    assert_true(stroke_hit(p, InkSweep(50, -100, 50, 100, 0)))
    assert_true(not stroke_hit(p, InkSweep(50, 1, 50, 1, 0)))
    # Independent analytic circle oracle, including sweep closest points.
    p = List[InkVertex]()
    p.append(InkVertex(3, -2, 6))
    for i in range(200):
        var y = Float64(i-100)/10
        assert_equal(stroke_hit(p, InkSweep(-20, y, 20, y, 0.5)), abs(y+2) <= 3.5)
    print("PASS analytic taper, round caps, degenerate strips, zero length, fast sweep, invalid queries")


def fixtures(count: Int, dense: Bool) -> List[Mark]:
    var marks = List[Mark]()
    marks.reserve(count)
    var state: UInt64 = 123456789
    for i in range(count):
        state = state*6364136223846793005+1442695040888963407
        var x = Float64(Int((state >> 16) % 1000000)-500000)/10
        state = state*6364136223846793005+1442695040888963407
        var y = Float64(Int((state >> 16) % 1000000)-500000)/10
        if dense:
            x = Float64(i%1000)*0.0001
            y = Float64(i//1000)*0.0001
        else:
            x += Float64(i)*1e-9
        # Distinct owned paths, not 100k references to one tiny path.
        var points = List[InkVertex]()
        points.reserve(4)
        points.append(InkVertex(x-7, y-1, 1))
        points.append(InkVertex(x, y, 4+Float64(i%7)/10))
        points.append(InkVertex(x+7, y+2, 0.5))
        points.append(InkVertex(x+9, y-3, 2))
        marks.append(Mark(points^, 0x202332FF))
    return marks^


def fallback_checks() raises:
    var marks = fixtures(500, False)
    var alive = List[Bool](length=len(marks), fill=True)
    var index = PickIndex(4096, 64, 4)
    index.rebuild(marks)
    assert_true(index.indexed_count < len(marks))
    assert_true(index.retained_bytes() <= 4096)
    var sweep = InkSweep(-1e6, 0, 1e6, 0, 10000)
    equal_hits(brute(marks, alive, sweep), indexed(marks, alive, index, sweep))
    var zero = PickIndex(0)
    zero.rebuild(marks)
    equal_hits(brute(marks, alive, sweep), indexed(marks, alive, zero, sweep))
    assert_equal(zero.retained_bytes(), 0)
    # An arbitrary long path consumes one mark entry, no per-vertex index memory.
    var long_points = List[InkVertex]()
    for i in range(100000):
        long_points.append(InkVertex(Float64(i)-50000, Float64(i%2), 2))
    var overflow = PickIndex(4096, 1, 2)
    assert_true(overflow.insert(0, long_points))
    var out = overflow.query(InkSweep(-100, -100, -100, 100, 0))
    assert_equal(len(out.slots), 1)
    assert_true(stroke_hit(long_points, InkSweep(-100, -100, -100, 100, 0)))
    assert_true(overflow.retained_bytes() <= 4096)
    assert_true(not overflow.insert(0, long_points))
    # Negative coordinates, boundaries, empty mark, pressure disc and tombstones.
    var local = fixtures(20, True)
    var live = List[Bool](length=20, fill=True)
    local[0].points.clear()
    live[19] = False
    var grid = PickIndex(65536, 0.001, 1)
    grid.rebuild(local)
    var tap = InkSweep(0, 0, 0, 0, 0)
    equal_hits(brute(local, live, tap), indexed(local, live, grid, tap))
    assert_equal(topmost(local, live, grid, tap), 18)
    grid.clear()
    for i in range(len(local)):
        assert_true(grid.insert(i, local[i].points))
    equal_hits(brute(local, live, tap), indexed(local, live, grid, tap))
    var rejected = False
    try:
        var invalid = PickIndex(10, 0)
    except:
        rejected = True
    assert_true(rejected)
    print("PASS zero/tiny cap, prefix fallback, huge sweep, 100k-vertex overflow, tombstones, rebuild")


def completeness_checks() raises:
    var marks = fixtures(1000, False)
    var alive = List[Bool](length=len(marks), fill=True)
    var index = PickIndex(65536, 32, 4)
    index.rebuild(marks)
    for q in range(100):
        var target = (q*97)%len(marks)
        var x = marks[target].points[1].x
        var y = marks[target].points[1].y
        var sweep = InkSweep(x-1000, y-100, x+1000, y+100, Float64(q%10))
        var candidates = index.query(sweep)
        var present = List[Bool](length=len(marks), fill=False)
        for slot in candidates.slots:
            assert_true(slot >= 0 and slot < index.indexed_count)
            assert_true(not present[slot])
            present[slot] = True
        for slot in range(candidates.fallback_first, len(marks)):
            assert_true(not present[slot])
            present[slot] = True
        # Compare membership per slot, not just aggregate benchmark checksums.
        for slot in range(len(marks)):
            if stroke_hit(marks[slot].points, sweep):
                assert_true(present[slot])
        equal_hits(brute(marks, alive, sweep), indexed(marks, alive, index, sweep))
    var dense = fixtures(100, True)
    index.rebuild(dense)
    var all = index.query(InkSweep(-20, -20, 20, 20, 1))
    assert_equal(all.fallback_first, 0)
    assert_equal(len(all.slots), 0)
    # Empty drawing has neither cached candidates nor fallback work.
    var empty = List[Mark]()
    index.rebuild(empty)
    var none = index.query(InkSweep(0, 0, 0, 0, 1))
    assert_equal(none.fallback_first, 0)
    assert_equal(len(none.slots), 0)
    print("PASS 100 deterministic per-slot candidate completeness checks, dense bypass, empty document")


def benchmark(name: String, dense: Bool, queries: Int) raises:
    var marks = fixtures(100000, dense)
    var alive = List[Bool](length=len(marks), fill=True)
    for i in range(0, len(marks), 11):
        alive[i] = False
    var index = PickIndex(16*1024*1024)
    var before = perf_counter_ns()
    index.rebuild(marks)
    var build_ns = perf_counter_ns()-before
    assert_equal(index.indexed_count, len(marks))
    assert_true(index.retained_bytes() <= 16*1024*1024)
    var brute_ns: Int = 0
    var grid_ns: Int = 0
    var topmost_ns: Int = 0
    var brute_topmost_ns: Int = 0
    var brute_checks = 0
    var grid_checks = 0
    var total_hits = 0
    for i in range(queries):
        var target = (i*7919+1451)%len(marks)
        var x = marks[target].points[1].x
        var y = marks[target].points[1].y
        var sweep = InkSweep(x-15, y-8, x+15, y+8, 2)
        if i%2 == 0:
            sweep = InkSweep(x, y, x, y, 2)
        before = perf_counter_ns()
        var a = brute(marks, alive, sweep)
        brute_ns += perf_counter_ns()-before
        before = perf_counter_ns()
        var b = indexed(marks, alive, index, sweep)
        grid_ns += perf_counter_ns()-before
        equal_hits(a, b)
        before = perf_counter_ns()
        var selected = topmost(marks, alive, index, sweep)
        topmost_ns += perf_counter_ns()-before
        before = perf_counter_ns()
        var brute_selected = brute_topmost(marks, alive, sweep)
        brute_topmost_ns += perf_counter_ns()-before
        assert_equal(selected, a.topmost)
        assert_equal(selected, brute_selected)
        brute_checks += a.exact_checks
        grid_checks += b.exact_checks
        total_hits += a.count
    print(name, " marks=", len(marks), " queries=", queries, " build_ms=", Float64(build_ns)/1e6,
          " brute_ms=", Float64(brute_ns)/1e6, " indexed_ms=", Float64(grid_ns)/1e6,
          " indexed_topmost_ms=", Float64(topmost_ns)/1e6,
          " brute_topmost_ms=", Float64(brute_topmost_ns)/1e6,
          " brute_exact=", brute_checks, " indexed_exact=", grid_checks, " hits=", total_hits,
          " cache_bytes=", index.retained_bytes(), " query_capacity_bytes<=", len(marks)*size_of[Int](),
          " geometry_payload_bytes=", len(marks)*4*size_of[InkVertex]())


def main() raises:
    geometry_checks()
    fallback_checks()
    completeness_checks()
    benchmark("random_offscreen", False, 32)
    benchmark("dense_overlap", True, 6)
    print("PASS exact pressure picking and bounded broadphase comparisons")
