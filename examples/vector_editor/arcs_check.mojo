"""Check ellipse branches independently of the cubic construction."""
from std.math import sqrt, atan2, sin, cos
from moxi_vector.arcs import arc_path, ArcMode, PI
from moxi_vector.bezier import BezierPath, BezierKind, bezier_fill_valid
from moxi_vector.svg_import import import_svg_path, SvgImportTransform


def check_sweep(path: BezierPath, count: Int, start: Int, sweep: Int) raises:
    var angle = Float64(start-90)*PI/180
    var total = Float64(0)
    for i in range(count):
        var s = path.segment(i)
        assert s.kind == BezierKind.CUBIC
        for j in range(33):
            var p = s.at(Float64(j)/32)
            var u = (p.x-300)/150
            var v = (p.y-200)/50
            assert abs(sqrt(u*u+v*v)-1) < 0.00000425
            var diff = atan2(v,u)-angle
            var step = atan2(sin(diff),cos(diff))
            assert step*Float64(sweep) >= -1e-10
            total += step
            angle += step
    assert abs(total-Float64(sweep)*PI/180) < 1e-11


def imported() raises:
    # Start and end on a known tilted ellipse. Check both routes and both
    # directions after a reflection, shear and translation.
    var t = SvgImportTransform(-1,0,0.5,1,625,12)
    var phi = PI*37/180
    var c = cos(phi)
    var s = sin(phi)
    var x = 300+150*c
    var y = 200+150*s
    var u = 300-50*s
    var v = 200+50*c
    for large in range(2):
        for forward in range(2):
            var reverse = large == forward
            var data = String("M",u if reverse else x," ",v if reverse else y)
            data += String("A150 50 37 ",large,forward," ",x if reverse else u," ",y if reverse else v)
            var path = import_svg_path(data,t)
            var total = Float64(0)
            var prev = Float64(PI/2) if reverse else 0
            for i in range(path.segment_count()):
                var curve = path.segment(i)
                for j in range(65):
                    var p = curve.at(Float64(j)/64)
                    var dy = p.y-12-200
                    var dx = 625+0.5*(p.y-12)-p.x-300
                    var a = (dx*c+dy*s)/150
                    var b = (dy*c-dx*s)/50
                    assert abs(sqrt(a*a+b*b)-1)*150*1.5 < 0.001
                    var d = atan2(b,a)-prev
                    var step = atan2(sin(d),cos(d))
                    assert step >= -1e-10 if forward else step <= 1e-10
                    total += step
                    prev += step
            assert abs(abs(total)-Float64(1+2*large)*PI/2) < 1e-10
    var corrected = import_svg_path("M0 0a-2 -3 0 01100 0 2 3 0 01-100 0Z",filled=True)
    assert corrected.closed and corrected.count() >= 4
    for i in range(corrected.count()):
        var curve = corrected.segment(i)
        for j in range(33):
            var p = curve.at(Float64(j)/32)
            var a = (p.x-50)/50
            var b = p.y/75
            assert abs(sqrt(a*a+b*b)-1)*75 < 0.001
    assert import_svg_path("M0 0A7 30 12 0 1 0 0L5 5").count() == 2
    assert import_svg_path("M0 0A0 3 33 0 1 50 0").count() == 2
    assert import_svg_path("M0 0L40 0L20 20L0 0A8 7 37 1 1 0 0Z",filled=True).count() == 4
    assert import_svg_path("M1 0A1 1 0 0 1-1 0 1 1 0 0 1 1 0A1 1 0 0 1 1 0Z",filled=True).count() == 4
    assert import_svg_path("M0 0L40 0L20 20A0 7 37 1 1 0 0Z",filled=True).count() == 4
    var small = import_svg_path("M0 0A1 1 0 0 1 1.99999999999999 0")
    assert small.knot(small.count()-1).x == 1.99999999999999
    for d in ["M0 0A10 10 45 0 1 100 100","M0 0A10 20 22 1 0 15 25"]:
        var failed = False
        try:
            _ = import_svg_path(d,max_knots=2)
        except:
            failed = True
        assert failed
    print("SVG arc flags, sweep, affine rotation, radii correction, repetition and caps passed")


def main() raises:
    imported()
    for start in [0,1,45,90,130,270,359]:
        for sweep in [-359,-270,-181,-90,-45,-1,1,31,45,90,135,175,180,230,270,359]:
            for mode in [ArcMode.PIE,ArcMode.CHORD,ArcMode.OPEN]:
                var path = arc_path(mode,450,250,150,150,False,start,sweep)
                assert path.closed == (mode != ArcMode.OPEN)
                var n = path.count()-1
                if mode == ArcMode.PIE:
                    assert path.knot(n).x == 300 and path.knot(n).y == 200
                    n -= 1
                assert n >= 1 and n <= 8
                if path.closed:
                    assert bezier_fill_valid(path)
                check_sweep(path,n,start,sweep)
    var p = arc_path(ArcMode.PIE,0,0,30,70,True,0,-90)
    assert p.knot(0).x == 35 and p.knot(0).y == 0
    assert p.knot(2).x == 0 and p.knot(2).y == 35
    for sweep in [-360,0,360]:
        var failed = False
        try:
            _ = arc_path(ArcMode.PIE,0,0,30,70,True,0,sweep)
        except:
            failed = True
        assert failed
    print("Signed arcs, chords, pie slices, fill validity, exact extrema and constrained drags passed")
