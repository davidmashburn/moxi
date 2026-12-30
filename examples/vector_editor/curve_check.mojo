"""Certified cubic, simplifier and lossless polyline comparisons.

Run: mojo run -O3 -I src examples/vector_editor/curve_check.mojo
Add --raster for optional Inkscape/Pillow checks at 2 pixels per page unit.
All oracles use independent Bernstein evaluation and dense samples inside
each original edge, in addition to checking the core's continuous bounds.
The author vertices are bit-compared before and after fitting.
"""
from std.collections import List
from std.math import sin, cos, sqrt
from std.memory import bitcast
from std.sys import size_of, argv
from std.python import Python
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.reduce import InkReductionOptions, reduce_ink
from moxi_vector.curve import CurveKind, InkCurveSpan, InkCurveOptions, CurvedInk, fit_ink_curves, curve_svg_ink
from moxi_vector.svg_ink import SvgInkWriter


def same(a: InkVertex, b: InkVertex) raises:
    assert_equal(bitcast[DType.uint64](a.x),bitcast[DType.uint64](b.x))
    assert_equal(bitcast[DType.uint64](a.y),bitcast[DType.uint64](b.y))
    assert_equal(bitcast[DType.uint64](a.width),bitcast[DType.uint64](b.width))


def oracle(span: InkCurveSpan, t: Float64) -> InkVertex:
    var s = 1-t
    var c0 = s
    var c1: Float64 = 0
    var c2: Float64 = 0
    var c3 = t
    if span.kind == CurveKind.CUBIC:
        c0 = s*s*s
        c1 = 3*s*s*t
        c2 = 3*s*t*t
        c3 = t*t*t
    return InkVertex(c0*span.p0.x+c1*span.p1.x+c2*span.p2.x+c3*span.p3.x,
                     c0*span.p0.y+c1*span.p1.y+c2*span.p2.y+c3*span.p3.y,
                     c0*span.p0.width+c1*span.p1.width+c2*span.p2.width+c3*span.p3.width)


def verify(points: List[InkVertex], curves: CurvedInk, anchors: List[Int], options: InkCurveOptions) raises -> Float64:
    assert_equal(curves.source_count,len(points))
    assert_true(curves.control_count() <= len(points))
    assert_true(curves.max_candidate_span <= options.max_window)
    assert_true(curves.point_visits <= 10*len(points)*options.max_window)
    assert_true(curves.candidate_tests <= 8*len(points))
    assert_true(curves.max_geometry_error*options.zoom <= options.error_px)
    assert_true(curves.max_width_error*options.zoom <= options.width_error_px)
    assert_true(curves.valid_at_zoom(options.zoom))
    assert_true(not curves.valid_at_zoom(-1))
    if len(points) == 0:
        assert_equal(len(curves.spans),0)
        return 0
    var kept = List[Bool](length=len(points),fill=False)
    var previous = 0
    var measured: Float64 = 0
    for span in curves.spans:
        assert_equal(span.first,previous)
        previous = span.last
        assert_true(span.last >= span.first and span.last-span.first <= options.max_window)
        same(span.p0,points[span.first])
        same(span.p3,points[span.last])
        kept[span.first] = True
        kept[span.last] = True
        var knots = List[Float64]()
        knots.append(0)
        var length: Float64 = 0
        var min_x = span.p0.x
        var max_x = span.p0.x
        var min_y = span.p0.y
        var max_y = span.p0.y
        for i in range(span.first+1,span.last+1):
            var dx = points[i].x-points[i-1].x
            var dy = points[i].y-points[i-1].y
            length += sqrt(dx*dx+dy*dy)
            knots.append(length)
            min_x = min(min_x,points[i].x)
            max_x = max(max_x,points[i].x)
            min_y = min(min_y,points[i].y)
            max_y = max(max_y,points[i].y)
        for i in range(span.first,span.last):
            for subdivision in range(9):
                var u = Float64(subdivision)/8
                var t = u
                if length > 1e-12:
                    t = (knots[i-span.first]+u*(knots[i-span.first+1]-knots[i-span.first]))/length
                var p = points[i]
                var q = points[i+1]
                var x = p.x+u*(q.x-p.x)
                var y = p.y+u*(q.y-p.y)
                var width = p.width+u*(q.width-p.width)
                var value = oracle(span,t)
                var error = sqrt((value.x-x)*(value.x-x)+(value.y-y)*(value.y-y))
                measured = max(measured,error*options.zoom)
                assert_true(error*options.zoom <= options.error_px+1e-8)
                assert_true(abs(value.width-width)*options.zoom <= options.width_error_px+1e-8)
                assert_true(error <= span.geometry_bound+1e-8)
                assert_true(abs(value.width-width) <= span.width_bound+1e-8)
                # A cubic never exceeds the source-span bounding rectangle.
                assert_true(value.x >= min_x-1e-8 and value.x <= max_x+1e-8)
                assert_true(value.y >= min_y-1e-8 and value.y <= max_y+1e-8)
    assert_equal(previous,len(points)-1)
    for anchor in anchors:
        assert_true(kept[anchor])
    # Independently enumerate pressure extrema and >=30-degree features.
    for i in range(1,len(points)-1):
        var a = points[i-1]
        var b = points[i]
        var c = points[i+1]
        var dx0 = b.x-a.x
        var dy0 = b.y-a.y
        var dx1 = c.x-b.x
        var dy1 = c.y-b.y
        var l0 = sqrt(dx0*dx0+dy0*dy0)
        var l1 = sqrt(dx1*dx1+dy1*dy1)
        var before = b.width-a.width
        var after = c.width-b.width
        var extreme = ((before>0 and after<=0) or (before<0 and after>=0) or (before==0 and after!=0))
        if l0 <= 1e-12 or l1 <= 1e-12 or extreme or dx0*dx1+dy0*dy1 <= options.corner_cosine*l0*l1:
            assert_true(kept[i])
    return measured


def raw_svg(points: List[InkVertex]) raises -> String:
    var writer = SvgInkWriter()
    writer.write(String('<path fill="none" stroke="rgb(32,64,96)" stroke-width="',points[0].width,
                        '" stroke-linecap="round" stroke-linejoin="round" d="M',points[0].x,' ',points[0].y))
    for i in range(1,len(points)):
        writer.write(String('L',points[i].x,' ',points[i].y))
    if len(points) == 1:
        writer.write('l0 0')
    writer.write('"/>\n')
    return writer.take()


def run_fixture(name: String, points: List[InkVertex], anchors: List[Int],
                options: InkCurveOptions = InkCurveOptions()) raises:
    var original = points.copy()
    var start = perf_counter_ns()
    var curves = fit_ink_curves(points,anchors,options)
    var fitted = perf_counter_ns()
    var reduced = reduce_ink(points,anchors,InkReductionOptions(options.error_px/options.zoom,
        options.width_error_px/options.zoom,options.max_window,options.corner_cosine))
    var simplified = perf_counter_ns()
    var measured = verify(points,curves,anchors,options)
    for i in range(len(points)):
        same(points[i],original[i])
    var cubics = 0
    var lines = 0
    for span in curves.spans:
        cubics += Int(span.kind == CurveKind.CUBIC)
        lines += Int(span.kind == CurveKind.LINE)
    print("CURVE ",name," zoom=",options.zoom," raw=",len(points)," simplified=",len(reduced.points),
          " controls=",curves.control_count()," cubics=",cubics," lines=",lines,
          " bound_px=",curves.max_geometry_error*options.zoom," dense_px=",measured,
          " width_bound_px=",curves.max_width_error*options.zoom," fit_ms=",Float64(fitted-start)/1e6,
          " reduce_ms=",Float64(simplified-fitted)/1e6," visits=",curves.point_visits,
          " candidates=",curves.candidate_tests," cache_bytes=",curves.retained_bytes())
    if len(points) > 0 and curves.uniform_width:
        var curve_text = curve_svg_ink(curves,0x204060ff)
        var bounded = False
        try:
            _ = curve_svg_ink(curves,0x204060ff,curve_text.byte_length()-1)
        except:
            bounded = True
        assert_true(bounded)
        var lossless = raw_svg(points)
        var linear = raw_svg(reduced.points)
        print("SVG ",name," raw_bytes=",lossless.byte_length()," simplified_bytes=",linear.byte_length(),
              " cubic_bytes=",curve_text.byte_length())
        if len(points) > 10 and cubics > 0:
            assert_true(curve_text.find("C") >= 0)
    elif len(points) > 0:
        var rejected = False
        try:
            _ = curve_svg_ink(curves,0x204060ff)
        except:
            rejected = True
        assert_true(rejected)


def loops(count: Int, pressure: Bool = False) -> List[InkVertex]:
    var result = List[InkVertex](capacity=count)
    for i in range(count):
        var t = Float64(i)*6.283185307179586/Float64(count-1)
        var width: Float64 = 6
        if pressure:
            width = 2+5*(1-cos(t))
        result.append(InkVertex(128+80*cos(t),128+80*sin(t),width))
    return result^


def check_rejections() raises:
    var anchors = List[Int]()
    var points = List[InkVertex]()
    points.append(InkVertex(0,0,6))
    points.append(InkVertex(1,1,6))
    points.append(InkVertex(2,0,6))
    var rejected = False
    try:
        _ = fit_ink_curves(points,anchors,InkCurveOptions(max_segments=1))
    except:
        rejected = True
    assert_true(rejected)
    var duplicate = List[Int]()
    duplicate.append(1)
    duplicate.append(1)
    rejected = False
    try:
        _ = fit_ink_curves(points,duplicate)
    except:
        rejected = True
    assert_true(rejected)
    rejected = False
    try:
        _ = fit_ink_curves(points,anchors,InkCurveOptions(zoom=0))
    except:
        rejected = True
    assert_true(rejected)
    points[1].x = Float64(1)/Float64(0)
    rejected = False
    try:
        _ = fit_ink_curves(points,anchors)
    except:
        rejected = True
    assert_true(rejected)


def raster_checks() raises:
    var builtins = Python.import_module("builtins")
    var context = builtins.dict()
    builtins.exec(String("""
import pathlib, shutil, subprocess, tempfile, xml.etree.ElementTree as ET
from PIL import Image, ImageChops
scratch_peak=0
def compare(name, raw, curved):
    global scratch_peak
    header='<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">'
    with tempfile.TemporaryDirectory(prefix='moxi-curve-raster-') as root:
        root=pathlib.Path(root);images=[]
        for label,fragment in [('raw',raw),('curved',curved)]:
            svg=header+fragment+'</svg>'; ET.fromstring(svg)
            source=root/(label+'.svg');target=root/(label+'.png');source.write_text(svg)
            subprocess.run([shutil.which('inkscape'),str(source),'--export-type=png',
                            '--export-width=512','--export-height=512',
                            '--export-filename='+str(target)],check=True,
                           stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
            image=Image.open(target).convert('RGBA');background=Image.new('RGBA',image.size,'white')
            background.alpha_composite(image);images.append(background.convert('RGB'))
        diff=ImageChops.difference(*images);pixels=diff.getdata()
        changed=sum(max(p)>0 for p in pixels);maximum=max(max(p) for p in pixels)
        total=sum(sum(p) for p in pixels)
        scratch_peak=max(scratch_peak,sum(p.stat().st_size for p in root.iterdir()))
        print(f'CURVE_RASTER {name} changed={changed}/262144 max={maximum} abs_sum={total}',flush=True)
        assert changed<7864 and maximum<=128,(name,changed,maximum)
        if name in ('corner','tap'):
            assert changed==0,(name,changed,maximum)
"""),context)
    for kind in range(4):
        var points = loops(1001)
        var name = String("loop")
        if kind == 1:
            name = "cusps"
            points.clear()
            for i in range(1001):
                var t = Float64(i)*6.283185307179586/1000
                points.append(InkVertex(128+80*cos(t)*cos(t)*cos(t),128+80*sin(t)*sin(t)*sin(t),6))
        elif kind == 2:
            name = "corner"
            points.clear()
            for i in range(101):
                points.append(InkVertex(30+Float64(i),30,6))
            for i in range(1,101):
                points.append(InkVertex(130,30+Float64(i),6))
        elif kind == 3:
            name = "tap"
            points.clear()
            points.append(InkVertex(100.1234,100.5678,17.3333))
        var anchors = List[Int]()
        var options = InkCurveOptions(zoom=2,max_window=128)
        var curves = fit_ink_curves(points,anchors,options)
        _ = verify(points,curves,anchors,options)
        context["compare"](name,raw_svg(points),curve_svg_ink(curves,0x204060ff))
    builtins.exec("print('CURVE_RASTER scratch_peak_bytes=',scratch_peak,flush=True)",context)


def main() raises:
    var args = argv()
    if len(args) == 2 and args[1] == "--raster":
        raster_checks()
        return
    if len(args) != 1:
        raise Error("Expected optional --raster")
    check_rejections()
    var anchors = List[Int]()
    var empty = List[InkVertex]()
    run_fixture("empty",empty,anchors)
    var dot = List[InkVertex]()
    dot.append(InkVertex(12.1234,56.789,7))
    run_fixture("tap",dot,anchors)
    dot.append(InkVertex(12.1234,56.789,20))
    dot.append(InkVertex(12.1234,56.789,3))
    run_fixture("stationary_pressure",dot,anchors)
    var loop = loops(1001)
    run_fixture("loop_default",loop,anchors)
    run_fixture("loop",loop,anchors,InkCurveOptions(max_window=128))
    run_fixture("loop",loop,anchors,InkCurveOptions(zoom=4,max_window=128))
    run_fixture("loop",loop,anchors,InkCurveOptions(zoom=16,max_window=128))
    var pressure = loops(1001,True)
    run_fixture("pressure_extrema",pressure,anchors,InkCurveOptions(max_window=128))
    var corners = List[InkVertex]()
    for i in range(101):
        corners.append(InkVertex(Float64(i),0,6))
    for i in range(1,101):
        corners.append(InkVertex(100,Float64(i),6))
    for i in range(1,101):
        corners.append(InkVertex(100-Float64(i),100,6))
    run_fixture("corners",corners,anchors,InkCurveOptions(max_window=128))
    var rotated = List[InkVertex]()
    for i in range(101):
        rotated.append(InkVertex(20+Float64(i)*0.7,20+Float64(i)*0.4,6))
    for i in range(1,101):
        rotated.append(InkVertex(90-Float64(i)*0.4,60+Float64(i)*0.7,6))
    run_fixture("rotated_corner",rotated,anchors,InkCurveOptions(max_window=128))
    var contact = List[InkVertex]()
    contact.append(InkVertex(100,100,2))
    contact.append(InkVertex(100.000001,100,10))
    for i in range(1,21):
        contact.append(InkVertex(100+Float64(i)*3,100,10+Float64(i)*0.1))
    run_fixture("near_stationary_pressure",contact,anchors,InkCurveOptions(max_window=128))
    var contact_fit = fit_ink_curves(contact,anchors,InkCurveOptions(max_window=128))
    assert_equal(contact_fit.spans[0].last,1)
    var rapid = List[InkVertex]()
    for i in range(1001):
        rapid.append(InkVertex(Float64(i)*0.1,sin(Float64(i)*0.01),6+3*sin(Float64(i)*0.3)))
    run_fixture("rapid_pressure",rapid,anchors,InkCurveOptions(max_window=128))
    var retrace = List[InkVertex]()
    for i in range(201):
        var x = Float64(i)
        if i > 100:
            x = Float64(200-i)
        retrace.append(InkVertex(x,10,6))
    run_fixture("retrace",retrace,anchors,InkCurveOptions(max_window=128))
    var crossing = List[InkVertex]()
    var cusp = List[InkVertex]()
    for i in range(1001):
        var t = Float64(i)*6.283185307179586/1000
        crossing.append(InkVertex(128+80*sin(t),128+50*sin(2*t),6))
        cusp.append(InkVertex(128+80*cos(t)*cos(t)*cos(t),128+80*sin(t)*sin(t)*sin(t),6))
    anchors.append(500)
    run_fixture("crossing_anchored",crossing,anchors,InkCurveOptions(max_window=128))
    anchors.clear()
    run_fixture("cusps",cusp,anchors,InkCurveOptions(max_window=128))
    var long_trace = List[InkVertex](capacity=100_000)
    var chatter = List[InkVertex](capacity=100_000)
    for i in range(100_000):
        long_trace.append(InkVertex(Float64(i)*0.1,8*sin(Float64(i)*0.01),6))
        chatter.append(InkVertex(Float64(i)*0.1,0.0005*sin(Float64(i)*1.7),6))
    run_fixture("long_smooth",long_trace,anchors,InkCurveOptions(max_window=128))
    run_fixture("lossless_chatter",chatter,anchors,InkCurveOptions(error_px=0,width_error_px=0,max_window=128))
    run_fixture("strict_chatter",chatter,anchors,InkCurveOptions(error_px=1e-6,max_window=128))
    print("PASS cubic endpoint bits, unchanged author points, whole-edge certificates, dense independent oracle, anchors and caps")
