"""Portable lasso contracts, actual Studio edits, 131k-mark comparison.

mojo build -O3 -I src tests/vector_editor/lasso_check.mojo -o /tmp/moxi-lasso-check
No native app or dependencies. Benchmark clock() is macOS CPU microseconds.

2026-12-27 observed full suite:4x131072 actual Studio marks, local/interleaved
uniform/dense-cluster scenes;16-edge concave stars at3 zooms; ordered slot and
world bound equality vs full scan,64KiB cache fallback;138 burst budget/mode
contracts;262144-point giant-mark overrun; finite/cap/tiny/near-collinear cases.
Peak RSS37814272B,4.79s user /25.79s wall on a contended host. Broad-star512-row
bursts median95-376usCPU,p95383-873us,max966us; giant mark3.56msCPU. Sparse local
full query63us vs4.73ms brute; sparse interleaved692us vs5.23ms. Broad queries
60-91ms with either method. Timing is observational, not a wall-time deadline.
Native editor interactions, all adversarial FP tangencies, concurrent mutation,
OS allocation failure and cross-platform execution were not verified.
"""
from std.collections import List
from std.ffi import external_call
from std.math import cos, sin
from std.sys import argv, size_of
from std.testing import assert_equal, assert_true
from moxi_vector.ink import InkVertex
from moxi_vector.predicates import orientation_sign
from moxi_vector.lasso import Lasso, LassoSelection, LassoScan, select_lasso, LASSO_MAX_VERTICES
from moxi_vector.studio import Studio, Mark, LayerStyle
from moxi_vector.visibility import InkBounds


def ticks() -> Int:
    return external_call["clock",Int]()


def rectangle(x: Float64, y: Float64, w: Float64, h: Float64) raises -> Lasso:
    var lasso = Lasso()
    assert_true(lasso.append(x,y))
    assert_true(lasso.append(x+w,y))
    assert_true(lasso.append(x+w,y+h))
    assert_true(lasso.append(x,y+h))
    return lasso^



def star(cx: Float64, cy: Float64, size: Float64) raises -> Lasso:
    var lasso = Lasso()
    for i in range(16):
        var angle = Float64(i)*6.283185307179586/16
        var radius = size*(0.5 if i%2 == 0 else 0.25)
        assert_true(lasso.append(cx+cos(angle)*radius,cy+sin(angle)*radius))
    return lasso^

def dot(x: Float64, y: Float64, width: Float64 = 2) -> List[InkVertex]:
    var p = List[InkVertex]()
    p.append(InkVertex(x,y,width))
    return p^


def line(x0: Float64, y0: Float64, x1: Float64, y1: Float64,
         w0: Float64 = 2, w1: Float64 = 2) -> List[InkVertex]:
    var p = dot(x0,y0,w0)
    p.append(InkVertex(x1,y1,w1))
    return p^


def same(a: LassoSelection, b: LassoSelection) raises:
    assert_equal(len(a.slots),len(b.slots))
    assert_true(a.bounds == b.bounds)
    for i in range(len(a.slots)):
        assert_equal(a.slots[i],b.slots[i])
        if i>0:
            assert_true(a.slots[i]>a.slots[i-1])


def geometry() raises:
    # Cancellation erases this determinant in ordinary Float64 products.
    assert_equal(orientation_sign(0,0,1e12,1e12-1,1e12-1,1e12-2),-1)
    assert_equal(orientation_sign(0,0,1e12-1,1e12-2,1e12,1e12-1),1)
    assert_equal(orientation_sign(0,0,1e12,1e12,1e12-1,1e12-1),0)
    for power in range(11):
        var d = Float64(1<<power)
        for scale in range(1,5):
            var k = Float64(scale)*1e11
            assert_equal(orientation_sign(0,0,k,k-d,k-d,k-2*d),-1)
    var tiny = rectangle(0,0,1e-200,1e-200)
    assert_true(tiny.valid())
    assert_true(tiny.contains(5e-201,5e-201))
    assert_true(not tiny.contains(-1e-201,5e-201))
    assert_true(tiny.touches(dot(5e-201,5e-201,1e-201)))
    assert_true(not tiny.touches(dot(-1e-201,-1e-201,2e-201)))
    var square = rectangle(0,0,10,10)
    assert_equal(square.vertex(2).x,10)
    assert_true(square.touches(dot(5,5)))
    assert_true(square.touches(dot(-1,5)))  # disc tangent, center outside
    assert_true(not square.touches(dot(-1.000001,5)))
    assert_true(square.touches(line(-10,5,20,5)))  # no author vertex inside
    assert_true(not square.touches(line(-10,-3,20,-3)))
    assert_true(square.touches(line(-100,5,100,5,30,30)))  # lasso fully in strip
    assert_true(square.touches(line(-5,5,-5,5,1,12)))  # stationary pressure jump
    assert_true(not square.touches(line(-5,5,-5,5,1,2)))
    assert_true(square.touches(line(-2,12,12,-2,1,7)))  # turn/crossing pressure
    var reversal = line(-5,-5,15,15,0.2,0.4)
    reversal.append(InkVertex(-5,-5,2))
    assert_true(square.touches(reversal))
    var outside = List[InkVertex]()
    outside.append(InkVertex(-3,-3,1))
    outside.append(InkVertex(13,-3,1))
    outside.append(InkVertex(13,13,1))
    assert_true(not square.touches(outside))
    var empty = List[InkVertex]()
    assert_true(not square.touches(empty))
    var invalid = dot(5,5)
    invalid.append(InkVertex(0,0,-1))
    assert_true(not square.touches(invalid))
    invalid[1] = InkVertex(Float64(0)/Float64(0),0,1)
    assert_true(not square.touches(invalid))
    var limited = Lasso(1000000)
    for i in range(LASSO_MAX_VERTICES):
        var angle = Float64(i)*6.283185307179586/Float64(LASSO_MAX_VERTICES)
        assert_true(limited.append(cos(angle),sin(angle)))
    assert_true(not limited.append(3,3))
    assert_equal(limited.count(),LASSO_MAX_VERTICES)
    assert_true(limited._points.capacity()*size_of[InkVertex]()<=49152)
    # Concave L; analytic integer-grid reference is independent of ray casting.
    var concave = Lasso()
    var outline: List[InkVertex] = [InkVertex(0,0,0),InkVertex(10,0,0),InkVertex(10,3,0),
                                    InkVertex(3,3,0),InkVertex(3,10,0),InkVertex(0,10,0)]
    for p in outline:
        assert_true(concave.append(p.x,p.y))
    for y in range(-2,13):
        for x in range(-2,13):
            var expected = 0<=x<=10 and 0<=y<=10 and (x<=3 or y<=3)
            assert_equal(concave.contains(Float64(x),Float64(y)),expected)
    assert_true(not concave.touches(dot(7,7)))
    assert_true(concave.touches(dot(3.5,7)))
    # Bow tie has zero signed area but two nonempty even-odd lobes.
    var bow = Lasso()
    assert_true(bow.append(0,0))
    assert_true(bow.append(10,10))
    assert_true(bow.append(0,10))
    assert_true(bow.append(10,0))
    assert_true(bow.valid())
    assert_true(bow.contains(5,2))
    assert_true(bow.contains(5,8))
    assert_true(bow.contains(5,5))
    assert_true(not bow.contains(1,5))
    # Retracing a closed loop twice cancels its interior under even-odd fill.
    var twice = Lasso()
    for _ in range(2):
        assert_true(twice.append(0,0))
        assert_true(twice.append(10,0))
        assert_true(twice.append(10,10))
        assert_true(twice.append(0,10))
    assert_true(not twice.contains(5,5))
    assert_true(twice.contains(0,5))  # traced boundary remains touch-inclusive
    # No decimation or accidental finite-input acceptance.
    var cap = Lasso(3)
    assert_true(cap.append(0,0))
    assert_true(cap.append(0,0))
    assert_equal(cap.count(),1)
    assert_true(cap.append(1,0))
    assert_true(not cap.valid())
    assert_true(cap.append(0,1))
    assert_true(cap.valid())
    assert_true(not cap.append(2,2))
    assert_equal(cap.count(),3)
    assert_true(not cap.append(Float64(1)/Float64(0),0))
    cap.clear()
    assert_equal(cap.count(),0)
    assert_true(not cap.valid())
    var degenerate = Lasso()
    assert_true(degenerate.append(0,0))
    assert_true(degenerate.append(2,2))
    assert_true(degenerate.append(1,1))
    assert_true(not degenerate.valid())
    assert_true(not degenerate.touches(dot(1,1)))
    # Translation invariance compared with independent materialization.
    for i in range(100):
        var dx = Float64(i-50)*0.25
        var dy = Float64(i%9-4)*0.25
        var original = line(-3,2,13,8,0.1,Float64(i%11))
        var translated = List[InkVertex]()
        for p in original:
            translated.append(InkVertex(p.x+dx,p.y+dy,p.width))
        assert_equal(concave.touches(original,dx,dy),concave.touches(translated))
    print("PASS exact orientation cancellation, caps/degenerates, concave/even-odd/boundary, discs/quads/pressure/reversal, translations")


def model() raises:
    var studio = Studio()
    assert_true(studio.change_layer(1,LayerStyle(True,False,100)))
    for i in range(40):
        var p = dot(Float64(i)*3,5)
        studio.append_mark(Mark(p^,0x000000ff,i%2))
    studio.current_layer = 0
    var lasso = rectangle(-2,-2,32,20)
    var a = select_lasso(studio,lasso)
    var b = select_lasso(studio,lasso,use_visibility=False)
    same(a,b)
    assert_equal(len(a.slots),6)
    assert_equal(a.slots[0],0)
    assert_equal(a.slots[5],10)
    assert_true(a.bounds.contains(studio.bounds(0)))
    # Hidden preview is live, independent of cache and revision.
    studio.marks[2].hidden = True
    same(select_lasso(studio,lasso),select_lasso(studio,lasso,use_visibility=False))
    assert_equal(len(select_lasso(studio,lasso).slots),5)
    studio.marks[2].hidden = False
    var moves: List[Int] = [0,2]
    var before = studio.marks[0].points[0]
    assert_true(studio.move_marks(moves,100,0))
    assert_equal(studio.marks[0].points[0].x,before.x)
    assert_equal(len(select_lasso(studio,lasso).slots),4)
    var moved_lasso = rectangle(99,4,2,2)
    var moved_selection = select_lasso(studio,moved_lasso)
    assert_true(moved_selection.bounds.contains(studio.bounds(0)))
    assert_true(not moved_selection.bounds.contains(InkBounds(-1,4,1,6)))
    same(select_lasso(studio,lasso),select_lasso(studio,lasso,use_visibility=False))
    studio.undo()
    assert_equal(len(select_lasso(studio,lasso).slots),6)
    studio.redo()
    assert_equal(len(select_lasso(studio,lasso).slots),4)
    studio.undo()
    assert_true(studio.edit_point(0,0,InkVertex(200,200,2)))
    same(select_lasso(studio,lasso),select_lasso(studio,lasso,use_visibility=False))
    studio.undo()
    assert_true(studio.change_layer(0,LayerStyle(True,True,100)))
    assert_equal(len(select_lasso(studio,lasso).slots),0)
    studio.undo()
    assert_true(studio.change_layer(0,LayerStyle(False,False,100)))
    assert_equal(len(select_lasso(studio,lasso).slots),0)
    studio.undo()
    studio.current_layer = 1
    assert_equal(len(select_lasso(studio,lasso).slots),5)
    studio.current_layer = 0
    # Uncached tail remains exact after visibility budget exhaustion/release.
    studio.layers[0].visibility.release()
    studio.layers[0].visibility.max_bytes = 544
    for position in range(len(studio.layers[0].slots)):
        var slot = studio.layers[0].slots[position]
        _ = studio.layers[0].visibility.append_at(position,studio.bounds(slot))
    assert_true(studio.layers[0].visibility.retained_bytes()<=544)
    assert_true(studio.layers[0].visibility.count()<len(studio.layers[0].slots))
    same(select_lasso(studio,lasso),select_lasso(studio,lasso,use_visibility=False))
    var failed = False
    try:
        _ = select_lasso(studio,lasso,max_results=2)
    except:
        failed = True
    assert_true(failed)
    assert_equal(len(select_lasso(studio,lasso).slots),6)
    print("PASS actual Studio noncontiguous layer slots, hidden/locked/visible, move/point undo-redo, bounds, cap failure and uncached tail")



def incremental() raises:
    var studio = Studio()
    for i in range(257):
        var p = line(Float64(i)*2,0,Float64(i)*2+1,1)
        studio.append_mark(Mark(p^,0xffffffff))
    var lasso = rectangle(60,-10,100,20)
    var expected = select_lasso(studio,lasso)
    for budget in range(1,70):
        for indexed in range(2):
            var scan = LassoScan(studio,lasso,use_visibility=indexed == 1)
            while not scan.done:
                var before = scan.position
                var points = scan.points_tested
                _ = scan.advance(studio,lasso,max_candidates=budget,max_points=7)
                assert_true(scan.position>before)
                assert_true(scan.position-before<=budget)
                assert_true(scan.points_tested-points<=8)
            assert_equal(scan.hits(),len(expected.slots))
            same(scan.take_result(),expected)
    var scan = LassoScan(studio,lasso)
    assert_true(not scan.advance(studio,lasso,max_candidates=0))
    assert_equal(scan.position,0)
    var failed = False
    try:
        _ = scan.take_result()
    except:
        failed = True
    assert_true(failed)
    # Source mutation, layer change, lasso change and transient invalidation.
    for mutation in range(4):
        var pending = LassoScan(studio,lasso)
        if mutation == 0:
            var extra = dot(0,0)
            studio.append_mark(Mark(extra^,0xffffffff))
        elif mutation == 1:
            studio.current_layer = -1
        elif mutation == 2:
            assert_true(lasso.append(60,-10))
        else:
            _ = studio.layers[0].visibility.invalidate(0)
        failed = False
        try:
            _ = pending.advance(studio,lasso)
        except:
            failed = True
        assert_true(failed)
        studio.current_layer = 0
    # Completion still checks transient cache changes before result publication.
    var completed = LassoScan(studio,lasso)
    while not completed.advance(studio,lasso):
        pass
    _ = studio.layers[0].visibility.invalidate(0)
    failed = False
    try:
        _ = completed.advance(studio,lasso)
    except:
        failed = True
    assert_true(failed)
    # A cap error permanently poisons the scan, including an error at its end.
    var limited = LassoScan(studio,lasso,max_results=1)
    failed = False
    try:
        _ = limited.advance(studio,lasso,max_candidates=10000)
    except:
        failed = True
    assert_true(failed)
    failed = False
    try:
        _ = limited.advance(studio,lasso)
    except:
        failed = True
    assert_true(failed)
    print("PASS resumable exact equality for 138 budget/mode pairs, ordinal/point caps, revision/layer/lasso/transient cancellation, permanent result-cap failure")


def stats(mut samples: List[Int]) -> String:
    # Small bounded benchmark-only insertion sort; no extra scratch array.
    for i in range(1,len(samples)):
        var value = samples[i]
        var j = i
        while j>0 and samples[j-1]>value:
            samples[j] = samples[j-1]
            j -= 1
        samples[j] = value
    var n = len(samples)
    return String("bursts=",n," median_cpu_us=",samples[n//2],
                  " p95_cpu_us=",samples[min(n-1,(95*n)//100)]," max_cpu_us=",samples[n-1])


def giant() raises:
    comptime N = 262144
    var studio = Studio()
    var points = List[InkVertex](capacity=N)
    for i in range(N):
        var edge = i%4
        points.append(InkVertex(0.0 if edge<2 else 100.0,0.0 if edge == 0 or edge == 3 else 100.0,
                                Float64(1+i%7)))
    studio.append_mark(Mark(points^,0x000000ff))
    var lasso = rectangle(40,40,10,10)
    var scan = LassoScan(studio,lasso)
    var before = ticks()
    assert_true(scan.advance(studio,lasso,max_candidates=1,max_points=8192))
    var elapsed = ticks()-before
    assert_equal(scan.points_tested,N)
    assert_equal(scan.hits(),0)
    print("GIANT points=",N," budget=8192 one_mark_cpu_us=",elapsed,
          " author_bytes=",N*size_of[InkVertex]())

def compare(interleaved: Bool, clustered: Bool = False) raises:
    comptime N = 131072
    var studio = Studio()
    for i in range(N):
        var cell = (i*48271)&(N-1) if interleaved else i
        var x = Float64(cell%512)*20
        var y = Float64(cell//512)*20
        if clustered:
            var cluster = cell//8192
            var local = cell%8192
            x = Float64(cluster%4)*3000+Float64(local%128)*4
            y = Float64(cluster//4)*2000+Float64(local//128)*4
        var p = line(x,y,x+6,y+2,2,6)
        p.append(InkVertex(x+8,y-2,1))
        studio.append_mark(Mark(p^,0x123456ff))
    for zoom in range(3):
        var total_brute = 0
        var total_indexed = 0
        var total_candidates = 0
        var hits = 0
        for repeat in range(6):
            var size = Float64(80 if zoom == 0 else (1200 if zoom == 1 else 20000))
            var cx = 100.0+Float64(repeat)*50 if clustered else 500.0+Float64(repeat)*317
            var cy = 100.0+Float64(repeat)*15 if clustered else 500.0+Float64(repeat)*179
            var lasso = star(cx,cy,size)
            var t = ticks()
            var a = select_lasso(studio,lasso,use_visibility=False)
            var u = ticks()
            var b = select_lasso(studio,lasso)
            var v = ticks()
            same(a,b)
            total_brute += u-t
            total_indexed += v-u
            total_candidates += b.candidates
            hits += len(b.slots)
        var burst_size = Float64(80 if zoom == 0 else (1200 if zoom == 1 else 20000))
        var burst_lasso = star(100.0 if clustered else 500.0,100.0 if clustered else 500.0,burst_size)
        var pending = LassoScan(studio,burst_lasso)
        var samples = List[Int]()
        while not pending.done:
            var before = ticks()
            _ = pending.advance(studio,burst_lasso,max_candidates=512,max_points=8192)
            samples.append(ticks()-before)
        same(pending.take_result(),select_lasso(studio,burst_lasso,use_visibility=False))
        print("BURST clustered=",clustered," interleaved=",interleaved," zoom=",zoom," ",stats(samples))
        print("QUERY clustered=",clustered," interleaved=",interleaved," zoom=",zoom," marks=",N,
              " hits_avg=",Float64(hits)/6," candidates_avg=",Float64(total_candidates)/6,
              " brute_cpu_ms=",Float64(total_brute)/6000," blocks_cpu_ms=",Float64(total_indexed)/6000)
    print("INDEX bytes=",studio.layers[0].visibility.retained_bytes())
    # A deliberately tiny index keeps its cached prefix and scans the tail.
    studio.layers[0].visibility.release()
    studio.layers[0].visibility.max_bytes = 65536
    for position in range(N):
        _ = studio.layers[0].visibility.append_at(position,studio.bounds(position))
    var small = star(100,100,80)
    var start = ticks()
    var capped = select_lasso(studio,small)
    var elapsed = ticks()-start
    same(capped,select_lasso(studio,small,use_visibility=False))
    assert_true(studio.layers[0].visibility.retained_bytes()<=65536)
    print("LOWMEM clustered=",clustered," interleaved=",interleaved,
          " bytes=",studio.layers[0].visibility.retained_bytes(),
          " cached=",studio.layers[0].visibility.count()," candidates=",capped.candidates," cpu_us=",elapsed)


def main() raises:
    geometry()
    model()
    incremental()
    giant()
    var args = argv()
    if len(args)<2 or args[1] != "--contracts":
        compare(False)
        compare(True)
        compare(False,True)
        compare(True,True)
