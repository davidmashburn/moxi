"""Reproduce the compact SVG and independent raster experiments.

Run: mojo run -O3 -I src examples/vector_editor/svg_ink_check.mojo
Optional arguments: --bench (codec only), --raster (Inkscape checks only).

Requires installed Inkscape CLI and a Python with Pillow. Set
MOJO_PYTHON_LIBRARY to that Python's libpython if automatic discovery selects
another Python. Rasters are rendered at 2 pixels/page unit on transparent
backgrounds; independent references use polygons plus circles in an opacity
group. All temporary SVG/PNG files are automatically removed.
"""
from std.collections import List
from std.math import cos, sin
from std.python import Python
from std.sys import argv
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark, Studio, plain_svg
from moxi_vector.svg_ink import SvgInkWriter, svg_ink


def points_json(points: List[InkVertex]) -> String:
    var text = String("[")
    for i in range(len(points)):
        if i:
            text += ","
        var p = points[i]
        text += String("[", p.x, ",", p.y, ",", p.width, "]")
    return String(text, "]")


def fixture(mark_count: Int, count: Int, variable: Bool) -> Studio:
    var studio = Studio()
    for mark in range(mark_count):
        var points = List[InkVertex](capacity=count)
        for i in range(count):
            var width: Float64 = 6
            if variable:
                width += 3*sin(Float64(i)*0.17)
            points.append(InkVertex(Float64(mark%40)*20+Float64(i),
                                    Float64(mark//40)*20+sin(Float64(i)*0.11)*10, width))
        studio.append_mark(Mark(points^, 0x204060ff))
    return studio^


def check_bounds() raises:
    var points = List[InkVertex]()
    points.append(InkVertex(10.1234, 20.5678, 4))
    points.append(InkVertex(30.5678, 40.1234, 4))
    var fragment = svg_ink(points, 0x12345680)
    assert_true(fragment.find("10.123 20.568") >= 0)
    assert_true(fragment.find('rgb(18,52,86)') >= 0)
    assert_true(fragment.find('opacity="0.5019607843137255"') >= 0)
    var exact = svg_ink(points, 0x12345680, fragment.byte_length())
    assert_equal(fragment, exact)
    var rejected = False
    try:
        _ = svg_ink(points, 0x12345680, fragment.byte_length()-1)
    except:
        rejected = True
    assert_true(rejected)
    var writer = SvgInkWriter(100)
    writer.begin_page(256, 256)
    var before = writer.text.copy()
    rejected = False
    try:
        _ = writer.append_mark(points, 0x12345680)
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(before, writer.text)
    points[1].x = Float64(1)/Float64(0)
    rejected = False
    try:
        _ = svg_ink(points, 0xffffffff)
    except:
        rejected = True
    assert_true(rejected)
    points[1].x = 30
    var page = SvgInkWriter()
    page.begin_page(256, 256)
    _ = page.append_mark(points, 0xff000080)
    _ = page.append_mark(points, 0x0000ff40)
    page.finish_page()
    assert_true(page.text.find('rgb(255,0,0)') < page.text.find('rgb(0,0,255)'))
    assert_true(page.text.find('opacity="0.25098039215686274"') >= 0)
    print("PASS output bounds, atomic mark append, finite validation, RGB and alpha")


def benchmark(variable: Bool) raises:
    var studio = fixture(1000, 32, variable)
    var compact_bytes = 0
    var plain_bytes = 0
    for trial in range(3):
        var start = perf_counter_ns()
        var baseline = plain_svg(studio, 800, 600)
        var middle = perf_counter_ns()
        var writer = SvgInkWriter()
        writer.begin_page(800, 600)
        for i in range(len(studio.marks)):
            ref source = studio.marks[i]
            _ = writer.append_mark(source.points, source.color)
        writer.finish_page()
        var end = perf_counter_ns()
        compact_bytes = writer.text.byte_length()
        plain_bytes = baseline.byte_length()
        print("BENCH variable=", variable, " trial=", trial, " plain_bytes=", plain_bytes,
              " compact_bytes=", compact_bytes, " plain_ms=", Float64(middle-start)/1e6,
              " compact_ms=", Float64(end-middle)/1e6)
    assert_true(compact_bytes < plain_bytes)


def raster_checks() raises:
    var builtins = Python.import_module("builtins")
    var context = builtins.dict()
    builtins.exec(String("""
import json, math, pathlib, shutil, subprocess, tempfile
import xml.etree.ElementTree as ET
from PIL import Image, ImageChops
inkscape=shutil.which('inkscape')
assert inkscape, 'Inkscape CLI required'
scratch_peak=0
def compare(name, compact, points_text, color, exact, baseline):
    global scratch_peak
    points=json.loads(points_text)
    rgb=f'rgb({color>>24},{(color>>16)&255},{(color>>8)&255})'
    pieces=[]
    for i,(x,y,w) in enumerate(points):
        if i:
            x0,y0,w0=points[i-1]; dx=x-x0;dy=y-y0; length=math.hypot(dx,dy)
            nx,ny=(-dy/length,dx/length) if length>1e-12 else (0,1)
            q=[(x0+nx*w0/2,y0+ny*w0/2),(x0-nx*w0/2,y0-ny*w0/2),
               (x-nx*w/2,y-ny*w/2),(x+nx*w/2,y+ny*w/2)]
            pieces.append('<polygon points="'+' '.join(f'{a!r},{b!r}' for a,b in q)+'"/>')
        pieces.append(f'<circle cx="{x!r}" cy="{y!r}" r="{w/2!r}"/>')
    header='<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">'
    reference=header+f'<g fill="{rgb}" opacity="{(color&255)/255!r}">'+''.join(pieces)+'</g></svg>'
    candidate=header+compact+'</svg>'
    with tempfile.TemporaryDirectory(prefix='moxi-svg-ink-') as folder:
        folder=pathlib.Path(folder)
        images=[]
        # Render the actual writer output. Adding a second opacity attribute
        # produces invalid XML which a tolerant renderer may still accept.
        path=ET.fromstring(baseline).find('.//{http://www.w3.org/2000/svg}path')
        assert path is not None and float(path.get('opacity','1')) == (color&255)/255
        for label,svg in [('reference',reference),('compact',candidate),('baseline',baseline)]:
            source=folder/(label+'.svg');target=folder/(label+'.png')
            source.write_text(svg)
            subprocess.run([inkscape,str(source),'--export-type=png','--export-width=512',
                            '--export-height=512','--export-filename='+str(target)],
                           check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
            # Composite to white: transparent RGB is unspecified and irrelevant.
            image=Image.open(target).convert('RGBA')
            white=Image.new('RGBA',image.size,'white');white.alpha_composite(image)
            images.append(white.convert('RGB'))
        scratch_peak=max(scratch_peak,sum(p.stat().st_size for p in folder.iterdir()))
        diff=ImageChops.difference(images[0],images[1])
        pixels=diff.getdata(); changed=sum(max(p)>0 for p in pixels)
        gt2=sum(max(p)>2 for p in pixels); maximum=max(max(p) for p in pixels)
        total=sum(sum(p) for p in pixels)
        print(f'RASTER {name} exact_fallback={exact} changed={changed}/262144 gt2={gt2} max={maximum} abs_sum={total}',flush=True)
        # Independent primitives have different antialias compositing at
        # coincident boundaries. Large interior disagreement is unacceptable.
        assert gt2 < 1500 and total < 160000, (name,gt2,total)
        baseline_diff=ImageChops.difference(images[1],images[2])
        baseline_pixels=baseline_diff.getdata()
        baseline_changed=sum(max(p)>0 for p in baseline_pixels)
        baseline_max=max(max(p) for p in baseline_pixels)
        print(f'BASELINE {name} changed={baseline_changed} max={baseline_max}',flush=True)
        if exact:
            assert baseline_changed==0, (name,baseline_changed,baseline_max)
        else:
            assert baseline_changed<500 and baseline_max<=8, (name,baseline_changed,baseline_max)
"""), context)
    for kind in range(9):
        var points = List[InkVertex]()
        var name: String
        if kind == 0:
            name = "dot"
            points.append(InkVertex(80.1234, 80.5678, 17.3333))
        elif kind == 1:
            name = "ordinary"
            for i in range(20):
                points.append(InkVertex(30+Float64(i)*8, 80+sin(Float64(i)*0.14)*20, 7.3456))
        elif kind == 2:
            name = "pressure_loop"
            for i in range(61):
                var angle = Float64(i)*6.283185307179586/60
                points.append(InkVertex(128+cos(angle)*70, 128+sin(angle)*70, 7+5*sin(angle)))
        elif kind == 3:
            name = "abrupt_turn"
            points.append(InkVertex(30.1234, 30.5678, 6.2345))
            points.append(InkVertex(130.1234, 130.5678, 24.9876))
            points.append(InkVertex(150.3333, 30.1234, 3.4567))
        elif kind == 4:
            name = "pressure_at_rest"
            points.append(InkVertex(100.1234, 100.5678, 3))
            points.append(InkVertex(100.1235, 100.5679, 35))
            points.append(InkVertex(180.1234, 110.5678, 8))
        elif kind == 5:
            name = "reversal"
            points.append(InkVertex(30.1234, 80.5678, 8.2345))
            points.append(InkVertex(180.1234, 100.5678, 20.1234))
            points.append(InkVertex(50.1234, 85.5678, 12.3456))
        elif kind == 6:
            name = "thin"
            points.append(InkVertex(30.1234, 80.5678, 0.0001))
            points.append(InkVertex(180.1234, 100.5678, 0.008))
        elif kind == 7:
            name = "uniform_reversal"
            points.append(InkVertex(30, 60, 18))
            points.append(InkVertex(200, 60, 18))
            points.append(InkVertex(30, 60, 18))
        else:
            name = "uniform_at_rest"
            points.append(InkVertex(80.1234, 80.5678, 17.3333))
            points.append(InkVertex(80.1234, 80.5678, 17.3333))
        var writer = SvgInkWriter()
        var stats = writer.append_mark(points, 0x4070c080)
        var baseline = Studio()
        baseline.append_mark(Mark(points.copy(), 0x4070c080))
        context["compare"](name, writer.text, points_json(points), 0x4070c080, stats.exact_fallback,
                           plain_svg(baseline, 256, 256))
    builtins.exec("print('RASTER scratch_peak_bytes=',scratch_peak,flush=True)", context)


def main() raises:
    check_bounds()
    var args = argv()
    var bench_only = False
    var raster_only = False
    if len(args) == 2:
        bench_only = args[1] == "--bench"
        raster_only = args[1] == "--raster"
        if not bench_only and not raster_only:
            raise Error("Expected --bench or --raster")
    elif len(args) != 1:
        raise Error("Expected at most one argument")
    if not raster_only:
        benchmark(False)
        benchmark(True)
    if not bench_only:
        raster_checks()
