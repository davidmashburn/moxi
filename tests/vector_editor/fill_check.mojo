"""Nonzero fill contracts and 3..100000-point CPU/memory comparison.

mojo build -O3 -I src tests/vector_editor/fill_check.mojo -o /tmp/moxi-fill-check
Reference digests below were independently generated with macOS CoreGraphics
CGPathContainsPoint, both winding rules, over the exact off-boundary grid.
See fill.md for reference reproduction and measured results/limitations.
"""
from std.collections import List
from std.ffi import external_call
from std.math import cos, sin
from std.sys import size_of
from std.testing import assert_equal, assert_true
from moxi_vector.ink import InkVertex
from moxi_vector.predicates import orientation_sign
from moxi_vector.fill import (fill_valid, fill_bounds, fill_contains, fill_sweep_hit,
    fill_nearest_node, fill_lasso_hit, FILL_MAX_LASSO_POINTS)
from moxi_vector.lasso import Lasso
from moxi_vector.visibility import InkBounds


def ticks() -> Int:
    return external_call["clock",Int]()


def fixture(kind: Int) -> List[InkVertex]:
    var p = List[InkVertex]()
    p.append(InkVertex(0,0,13))
    if kind == 0:
        p.append(InkVertex(10,0,13))
        p.append(InkVertex(10,3,13))
        p.append(InkVertex(3,3,13))
        p.append(InkVertex(3,10,13))
        p.append(InkVertex(0,10,13))
    elif kind == 1:
        p.append(InkVertex(10,10,13))
        p.append(InkVertex(0,10,13))
        p.append(InkVertex(10,0,13))
    else:
        p.append(InkVertex(10,0,13))
        p.append(InkVertex(10,10,13))
        p.append(InkVertex(0,10,13))
        if kind == 2:
            p.append(InkVertex(0,0,13))
            p.append(InkVertex(10,0,13))
            p.append(InkVertex(10,10,13))
            p.append(InkVertex(0,10,13))
        elif kind == 3:
            p.append(InkVertex(0,0,13))
            p.append(InkVertex(0,10,13))
            p.append(InkVertex(10,10,13))
            p.append(InkVertex(10,0,13))
        elif kind == 4:
            p.append(InkVertex(0,0,13))
            p.append(InkVertex(3,3,13))
            p.append(InkVertex(3,7,13))
            p.append(InkVertex(7,7,13))
            p.append(InkVertex(7,3,13))
            p.append(InkVertex(3,3,13))
            p.append(InkVertex(0,0,13))
    return p^


def rectangle(x: Float64, y: Float64, w: Float64, h: Float64) -> List[InkVertex]:
    var p: List[InkVertex] = [InkVertex(x,y,0),InkVertex(x+w,y,0),
        InkVertex(x+w,y+h,0),InkVertex(x,y+h,0)]
    return p^


def reference_grid() raises:
    var counts: List[Int] = [816,800,1600,0,1344]
    var digests: List[Int] = [500565097,60997998,507276290,0,425891593]
    var even_counts: List[Int] = [816,800,0,0,1344]
    for kind in range(5):
        var p = fixture(kind)
        assert_true(fill_valid(p))
        var lasso = Lasso()
        for v in p:
            assert_true(lasso.append(v.x,v.y))
        var count = 0
        var digest = 0
        var even_count = 0
        for iy in range(-8,49):
            for ix in range(-8,49):
                var x = Float64(ix)/4+0.03125
                var y = Float64(iy)/4+0.078125
                var hit = fill_contains(p,x,y)
                count += Int(hit)
                digest = (digest*131+Int(hit))%1000000007
                even_count += Int(lasso.contains(x,y))
        assert_equal(count,counts[kind])
        assert_equal(digest,digests[kind])
        assert_equal(even_count,even_counts[kind])
        print("reference",kind,"nonzero",count,"digest",digest,"evenodd",even_count)


def contracts() raises:
    var empty = List[InkVertex]()
    assert_true(not fill_valid(empty))
    assert_true(fill_bounds(empty).is_empty())
    assert_equal(fill_nearest_node(empty,0,0,1),-1)
    var p: List[InkVertex] = [InkVertex(0,0,900),InkVertex(0,0,-9),InkVertex(10,0,2)]
    assert_true(not fill_valid(p))
    assert_true(not fill_contains(p,1,0))
    assert_true(not fill_sweep_hit(p,1,-1,1,1,1))
    assert_equal(fill_nearest_node(p,0,0,0),0)
    assert_equal(fill_nearest_node(p,5,0,5),0)
    assert_true(fill_bounds(p) == InkBounds(0,0,10,0))
    p.append(InkVertex(10,10,0))
    assert_true(fill_valid(p))
    assert_true(fill_contains(p,5,5)) # implicit diagonal closure boundary
    assert_true(fill_sweep_hit(p,4,6,6,4,0))
    assert_true(fill_sweep_hit(p,4,6,4,6,1.414213562373096))
    assert_true(not fill_sweep_hit(p,4,6,4,6,1.4142))
    assert_true(not fill_contains(p,4,6))
    assert_true(not fill_sweep_hit(p,4,6,4,6,0))
    assert_true(not fill_sweep_hit(p,0,0,1,1,-1))
    assert_equal(fill_nearest_node(p,5,0,4.9),-1)
    var square = rectangle(0,0,10,10)
    assert_true(fill_sweep_hit(square,-1,2,-1,8,1)) # ONLY implicit closing edge
    assert_true(not fill_sweep_hit(square,-1,2,-1,8,0.999999))
    assert_true(fill_sweep_hit(square,-2,5,12,5,0)) # no endpoints inside
    assert_true(fill_sweep_hit(square,2,2,3,3,0))
    assert_true(fill_sweep_hit(square,0,0,0,0,0))
    assert_true(not fill_contains(square,-0.001,5)) # width ignored
    var inner = rectangle(2,2,2,2)
    var outer = rectangle(-2,-2,14,14)
    var cross = rectangle(-5,4,20,2)
    var gap = rectangle(11,0,2,2)
    var touch = rectangle(-2,3,2,2)
    assert_true(fill_lasso_hit(square,inner))
    assert_true(fill_lasso_hit(square,outer))
    assert_true(fill_lasso_hit(square,cross))
    assert_true(fill_lasso_hit(square,touch))
    assert_true(not fill_lasso_hit(square,gap))
    var concave = fixture(0)
    var notch = rectangle(4,4,2,2)
    assert_true(not fill_lasso_hit(concave,notch))
    var ring = fixture(4)
    var hole = rectangle(4,4,2,2)
    assert_true(not fill_lasso_hit(ring,hole))
    assert_true(not fill_sweep_hit(ring,4,5,6,5,0.9))
    assert_true(fill_sweep_hit(ring,4,5,6,5,1))
    var cancelled = fixture(3)
    assert_true(not fill_contains(cancelled,5,5))
    assert_true(fill_contains(cancelled,0,5)) # documented traced-boundary contract
    assert_true(fill_sweep_hit(cancelled,-1,5,1,5,0))
    # Nonzero bowtie is valid despite zero shoelace area.
    var bow = fixture(1)
    assert_true(fill_valid(bow))
    assert_true(fill_contains(bow,5,5))
    assert_true(fill_contains(bow,5,2))
    assert_true(not fill_contains(bow,1,5))
    # Invalid tails fail closed even if the prefix would hit immediately.
    var bad = rectangle(0,0,10,10)
    bad.append(InkVertex(Float64("nan"),0,0))
    assert_true(not fill_valid(bad))
    assert_true(not fill_contains(bad,0,0))
    assert_true(not fill_sweep_hit(bad,0,0,1,1,1))
    assert_true(not fill_lasso_hit(bad,inner))
    assert_true(fill_bounds(bad).is_empty())
    assert_equal(fill_nearest_node(bad,0,0,1),-1)
    assert_true(not fill_contains(square,Float64("inf"),1))
    assert_true(not fill_sweep_hit(square,0,0,0,0,Float64("nan")))
    assert_true(not fill_lasso_hit(square,bad))
    assert_true(fill_bounds(square,Float64("inf"),0).is_empty())
    bad = rectangle(0,0,10,10)
    bad[1].x = 1e13
    assert_true(not fill_valid(bad))
    # Widths, including invalid width fields, have no fill semantics.
    square[0].width = Float64("nan")
    assert_true(fill_valid(square))
    assert_true(fill_contains(square,5,5))
    var many = List[InkVertex]()
    for i in range(FILL_MAX_LASSO_POINTS+1):
        many.append(InkVertex(Float64(i),Float64(i%2),0))
    assert_true(not fill_lasso_hit(square,many))
    # Tiny-coordinate and near-collinear filtered predicate regressions.
    var tiny: List[InkVertex] = [InkVertex(0,0,0),InkVertex(1e-200,0,0),InkVertex(0,1e-200,0)]
    assert_true(fill_valid(tiny))
    assert_true(fill_contains(tiny,1e-201,1e-201))
    assert_true(not fill_contains(tiny,9e-201,9e-201))
    assert_equal(fill_nearest_node(tiny,1e-201,0,2e-201),0)
    assert_true(fill_sweep_hit(tiny,-1e-201,1e-201,2e-201,1e-201,0))
    assert_equal(orientation_sign(0,0,1000000000000,999999999999,999999999999,999999999998),-1)
    var thin: List[InkVertex] = [InkVertex(0,0,0),
        InkVertex(1000000000000,999999999999,0),InkVertex(999999999999,999999999998,0)]
    assert_true(fill_valid(thin))
    assert_true(fill_contains(thin,0,0))
    for power in range(8,40):
        var d = Float64(1 << power)
        assert_equal(orientation_sign(0,0,d,d-1,d-1,d-2),-1)
        assert_equal(orientation_sign(0,0,d-1,d-2,d,d-1),1)
    var huge = rectangle(999999999990,999999999990,10,10)
    assert_true(fill_contains(huge,999999999995,999999999995))
    assert_true(fill_sweep_hit(huge,999999999989,999999999995,999999999989,999999999995,1))
    print("contracts PASS")


def offset_contracts() raises:
    var p = fixture(0)
    var moved = List[InkVertex]()
    for v in p:
        moved.append(InkVertex(v.x+100,v.y-50,v.width))
    assert_true(fill_bounds(p,100,-50) == fill_bounds(moved))
    for i in range(200):
        var x = Float64((i*17)%63)/4+95
        var y = Float64((i*31)%67)/4-55
        assert_equal(fill_contains(p,x,y,100,-50),fill_contains(moved,x,y))
        assert_equal(fill_sweep_hit(p,x,y,x+1,y+2,0.3,100,-50),
                     fill_sweep_hit(moved,x,y,x+1,y+2,0.3))
        assert_equal(fill_nearest_node(p,x,y,20,100,-50),fill_nearest_node(moved,x,y,20))
        var l = rectangle(x,y,1.1,0.9)
        assert_equal(fill_lasso_hit(p,l,100,-50),fill_lasso_hit(moved,l))
    assert_equal(p[0].x,0)
    assert_equal(p[0].y,0)
    print("offset contracts PASS")


def rect_distance2(x: Float64, y: Float64) -> Float64:
    var dx = max(0.0,max(-x,x-10))
    var dy = max(0.0,max(-y,y-10))
    return dx*dx+dy*dy


def reference_sweep(x0: Float64, y0: Float64, x1: Float64, y1: Float64) -> Float64:
    # Independent convex scalar minimization of exact point-to-AABB distance.
    var lo: Float64 = 0
    var hi: Float64 = 1
    for _ in range(90):
        var a = (2*lo+hi)/3
        var b = (lo+2*hi)/3
        var da = rect_distance2(x0+(x1-x0)*a,y0+(y1-y0)*a)
        var db = rect_distance2(x0+(x1-x0)*b,y0+(y1-y0)*b)
        if da<db:
            hi = b
        else:
            lo = a
    var t = (lo+hi)/2
    return min(rect_distance2(x0,y0),min(rect_distance2(x1,y1),
        rect_distance2(x0+(x1-x0)*t,y0+(y1-y0)*t)))


def sweep_comparison() raises:
    var p = rectangle(0,0,10,10)
    var checked = 0
    for i in range(10000):
        var x0 = Float64((i*43)%307)/10-10
        var y0 = Float64((i*79)%311)/10-10
        var x1 = Float64((i*101)%313)/10-10
        var y1 = Float64((i*137)%317)/10-10
        var radius = Float64(i%17)/8
        var d = reference_sweep(x0,y0,x1,y1)
        if abs(d-radius*radius)<1e-10 and d != 0:
            continue
        assert_equal(fill_sweep_hit(p,x0,y0,x1,y1,radius),d<=radius*radius)
        checked += 1
    print("independent convex sweep comparison",checked,"PASS")


def long_path(n: Int, star: Bool = False) -> List[InkVertex]:
    var p = List[InkVertex]()
    p.reserve(n)
    for i in range(n):
        var angle = Float64(i)*6.283185307179586/Float64(n)
        if star:
            angle *= 2
        p.append(InkVertex(cos(angle)*100,sin(angle)*100,Float64(i%11)))
    return p^



def long_reference(points: List[InkVertex], n: Int) raises:
    var count = 0
    var digest = 0
    for iy in range(-5,6):
        for ix in range(-5,6):
            var hit = fill_contains(points,Float64(ix)*23+0.03125,Float64(iy)*23+0.078125)
            count += Int(hit)
            digest = (digest*131+Int(hit))%1000000007
    assert_equal(count,27 if n == 3 else 61)
    assert_equal(digest,383426671 if n == 3 else 503748427)

def benchmark() raises:
    var sizes: List[Int] = [3,100,1000,10000,100000]
    var total = 0
    for n in sizes:
        var p = long_path(n)
        var lasso = rectangle(-1,-1,2,2)
        assert_true(fill_valid(p))
        long_reference(p,n)
        var contains_us = 0
        var sweep_us = 0
        var nearest_us = 0
        var lasso_us = 0
        for _ in range(9):
            var start = ticks()
            total += Int(fill_contains(p,0,0))
            contains_us += ticks()-start
            start = ticks()
            total += Int(fill_sweep_hit(p,-150,-101,150,-101,0.1))
            sweep_us += ticks()-start
            start = ticks()
            total += fill_nearest_node(p,99,0,10)
            nearest_us += ticks()-start
            start = ticks()
            total += Int(fill_lasso_hit(p,lasso))
            lasso_us += ticks()-start
        print("n",n,"point_bytes",p.capacity()*size_of[InkVertex](),
              "mean_cpu_us contains",Float64(contains_us)/9,"sweep",Float64(sweep_us)/9,
              "nearest",Float64(nearest_us)/9,"lasso",Float64(lasso_us)/9)
        var self_cross = long_path(n,True)
        assert_true(fill_valid(self_cross))
        assert_true(fill_contains(self_cross,0,0))
        long_reference(self_cross,n)
    print("benchmark guard",total)



def adverse_cases() raises:
    var n = 100000
    var ring = List[InkVertex]()
    ring.reserve(n+2)
    var half = n//2
    for i in range(half):
        var a = Float64(i)*6.283185307179586/Float64(half)
        ring.append(InkVertex(cos(a)*100,sin(a)*100,0))
    ring.append(InkVertex(100,0,0))
    for i in range(half):
        var a = Float64(half-i)*6.283185307179586/Float64(half)
        ring.append(InkVertex(cos(a)*80,sin(a)*80,0))
    ring.append(InkVertex(80,0,0))
    assert_true(fill_valid(ring))
    assert_true(not fill_contains(ring,0,0))
    assert_true(fill_contains(ring,90,0.1))
    var first = ticks()
    assert_true(not fill_sweep_hit(ring,0,0,0,0,79))
    print("adverse annulus eraser radius79 hole miss cpu_us",ticks()-first)
    first = ticks()
    assert_true(fill_sweep_hit(ring,-110,0,-101,0,1.1))
    print("adverse annulus eraser near-boundary hit cpu_us",ticks()-first)
    first = ticks()
    assert_true(fill_sweep_hit(ring,-110,0,110,0,0))
    print("adverse annulus crossing eraser cpu_us",ticks()-first)
    var sizes: List[Int] = [4,32,256,2048]
    for count in sizes:
        var l = List[InkVertex]()
        l.reserve(count)
        for i in range(count):
            var a = Float64(i)*6.283185307179586/Float64(count)
            l.append(InkVertex(cos(a)*50,sin(a)*50,0))
        var start = ticks()
        assert_true(not fill_lasso_hit(ring,l))
        print("adverse annulus vertices",len(ring),"lasso",count,"cpu_us",ticks()-start)
        var diamond = List[InkVertex]()
        diamond.reserve(count)
        for i in range(count):
            var quarter = max(1,count//4)
            var side = i//quarter
            var t = Float64(i%quarter)/Float64(quarter)
            var x: Float64
            var y: Float64
            if side == 0:
                x = 75*(1-t)
                y = 75*t
            elif side == 1:
                x = -75*t
                y = 75*(1-t)
            elif side == 2:
                x = -75*(1-t)
                y = -75*t
            else:
                x = 75*t
                y = -75*(1-t)
            diamond.append(InkVertex(x,y,0))
        start = ticks()
        assert_true(not fill_lasso_hit(ring,diamond))
        print("adverse overlapping-bbox diamond lasso",count,"cpu_us",ticks()-start)
    var collinear = List[InkVertex]()
    collinear.reserve(n)
    for i in range(n):
        collinear.append(InkVertex(Float64(i)*1000000,Float64(i)*999999,0))
    var start = ticks()
    assert_true(not fill_valid(collinear))
    print("adverse exact diagonal collinear",n,"cpu_us",ticks()-start)
    start = ticks()
    assert_true(fill_bounds(collinear).valid())
    print("adverse collinear bounds cpu_us",ticks()-start)
    var short: List[InkVertex] = [InkVertex(0,0,0),InkVertex(10,0,0),InkVertex(10,10,0)]
    # Hit through closure is tested at every edge direction and translation.
    for i in range(100):
        var dx = Float64(i)-50
        var dy = Float64(i%7)-3
        assert_true(fill_sweep_hit(short,dx+3,dy+6,dx+6,dy+3,0,dx,dy))
    print("adverse cases PASS")

def main() raises:
    contracts()
    reference_grid()
    offset_contracts()
    sweep_comparison()
    benchmark()
    adverse_cases()
    print("fill_check PASS")
