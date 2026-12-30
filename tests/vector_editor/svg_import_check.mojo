"""Portable path contracts; link test bridge for real Foundation XML import."""
from std.collections import List
from std.testing import assert_equal, assert_true
from std.math import sqrt
from std.ffi import external_call
from std.sys import argv
from moxi_vector.svg_import import import_svg_path, SvgImportTransform, SVG_IMPORT_ARC_MAX_ERROR
from moxi_vector.bezier import BezierPath, encode_bezier, decode_bezier, BezierKind, BezierSvgCursor
from moxi_vector.svg_stream import SvgStream, SvgByteSink


struct FileSink(SvgByteSink):
    var fd: Int32
    def __init__(out self, var path: String) raises:
        self.fd = external_call["creat",Int32](path.as_c_string_span().ptr(),UInt32(384))
        if self.fd < 0:
            raise Error('SVG import output create')
    def __deinit__(deinit self):
        if self.fd >= 0:
            _ = external_call["close",Int32](self.fd)
    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        return external_call["write",Int](Int(self.fd),data.unsafe_ptr(),len(data))


def rejection(text: String) raises:
    var failed = False
    try:
        _ = import_svg_path(text)
    except:
        failed = True
    assert_true(failed,text)


def conic_error(path: BezierPath, cx: Float64, cy: Float64, rx: Float64, ry: Float64,
                transform: SvgImportTransform = SvgImportTransform.identity()) raises -> Float64:
    """Independent implicit-ellipse check, including baked affine transforms."""
    var maximum: Float64 = 0
    var determinant = transform.a*transform.d-transform.b*transform.c
    for i in range(path.segment_count()):
        var segment = path.segment(i)
        for j in range(1025):
            var point = segment.at(Float64(j)/1024)
            var px = point.x-transform.e
            var py = point.y-transform.f
            var x = (transform.d*px-transform.c*py)/determinant
            var y = (-transform.b*px+transform.a*py)/determinant
            var u = (x-cx)/rx
            var v = (y-cy)/ry
            var radius = sqrt(u*u+v*v)
            var dx = rx*u*(1-1/radius)
            var dy = ry*v*(1-1/radius)
            var wx = transform.a*dx+transform.c*dy
            var wy = transform.b*dx+transform.d*dy
            maximum = max(maximum,sqrt(wx*wx+wy*wy))
    return maximum


def contracts() raises:
    var a = import_svg_path('M10 20 L30 40 H50 V60 C70 80 90 100 110 120 S130 140 150 160 Q170 180 190 200 T210 220 z')
    var b = import_svg_path('m10,20 20,20h20v20c20 20 40 40 60 60s20 20 40 40q20 20 40 40t20 20Z')
    assert_equal(encode_bezier(a),encode_bezier(b))
    assert_true(a.closed)
    var q = import_svg_path('M0 0Q3 6 6 0T12 0')
    assert_equal(q.knot(0).out_x,2)
    assert_equal(q.knot(0).out_y,4)
    assert_equal(q.knot(1).in_x,4)
    assert_equal(q.knot(1).in_y,4)
    assert_equal(q.knot(1).out_y,-4)
    var n = import_svg_path('M.5-.25L1e2-2.5e+1 1.2.3')
    assert_equal(n.count(),3)
    assert_equal(n.knot(1).x,100)
    assert_equal(n.knot(1).y,-25)
    assert_equal(n.knot(2).x,1.2)
    assert_equal(n.knot(2).y,0.3)
    var filled = import_svg_path('M0 0C0 10 10 10 0 0Z',filled=True)
    assert_equal(filled.count(),2)
    var t = SvgImportTransform(0,2,-2,0,10,20)
    var moved = import_svg_path('M1 2L3 4',t)
    assert_equal(moved.knot(0).x,6)
    assert_equal(moved.knot(0).y,22)
    assert_equal(t.stroke_scale(),2)
    var dot = import_svg_path('M167 315a3 3 0 1 1 6 0a3 3 0 1 1 -6 0Z',filled=True)
    var dot_absolute = import_svg_path('M167 315A3 3 0 1 1 173 315 3 3 0 1 1 167 315Z',filled=True)
    assert_equal(encode_bezier(dot),encode_bezier(dot_absolute))
    var compact_dot = import_svg_path('M167 315a3 3 0 116 0 3 3 0 11-6 0Z',filled=True)
    assert_equal(encode_bezier(dot),encode_bezier(compact_dot))
    assert_equal(dot.count(),4)
    assert_true(dot.closed)
    var dot_error: Float64 = 0
    for i in range(dot.segment_count()):
        for j in range(1025):
            var p = dot.segment(i).at(Float64(j)/1024)
            var dx = p.x-170
            var dy = p.y-315
            dot_error = max(dot_error,abs(sqrt(dx*dx+dy*dy)-3))
    assert_true(dot_error < SVG_IMPORT_ARC_MAX_ERROR)
    var frame = encode_bezier(dot)
    var restored = decode_bezier(frame)
    assert_equal(encode_bezier(restored),frame)
    var edited = restored.knot(0)
    edited.out_x += 0.25
    restored.set_knot(0,edited)
    assert_true(encode_bezier(restored) != frame)
    assert_equal(encode_bezier(dot),frame)
    var ellipse = import_svg_path('M30 20A10 5 0 0 1 20 25 10 5 0 0 1 10 20 10 5 0 0 1 20 15 10 5 0 0 1 30 20Z',filled=True)
    assert_equal(ellipse.count(),8)
    var reverse = import_svg_path('M30 20A10 5 0 0 0 20 15 10 5 0 0 0 10 20 10 5 0 0 0 20 25 10 5 0 0 0 30 20Z',filled=True)
    assert_equal(reverse.count(),8)
    assert_true(conic_error(ellipse,20,20,10,5) < SVG_IMPORT_ARC_MAX_ERROR)
    assert_true(conic_error(reverse,20,20,10,5) < SVG_IMPORT_ARC_MAX_ERROR)
    var affine = SvgImportTransform(-2,0.3,0.2,0.7,40,-7)
    var skewed = import_svg_path('M30 20A10 5 0 0 1 20 25 10 5 0 0 1 10 20 10 5 0 0 1 20 15 10 5 0 0 1 30 20Z',affine,filled=True)
    assert_true(conic_error(skewed,20,20,10,5,affine) < SVG_IMPORT_ARC_MAX_ERROR)
    assert_equal(skewed.knot(0).x,-16)
    assert_equal(skewed.knot(0).y,16)
    # Slight quarter residuals occur after decimal XML serialization. Compare
    # against the SVG endpoint-form center, independently of the axis shortcut.
    var residual_y: Float64 = 3*(1+9e-11)
    var near = import_svg_path(String('M10 0A10 3 0 0 1 0 ',residual_y))
    var prime_x: Float64 = 5
    var prime_y = -residual_y/2
    var chord_ratio = prime_x*prime_x/100+prime_y*prime_y/9
    var factor = sqrt((1-chord_ratio)/chord_ratio)
    var true_x = 5+factor*10*prime_y/3
    var true_y = residual_y/2-factor*3*prime_x/10
    assert_true(conic_error(near,true_x,true_y,10,3) < SVG_IMPORT_ARC_MAX_ERROR)
    assert_equal(near.knot(near.count()-1).y,residual_y)
    assert_equal(import_svg_path('M0 0A0 1 0 0 1 10 10').count(),2)
    assert_equal(import_svg_path('M-10000 0A10000 10000 0 1 1 10000 0').count(),9)
    assert_equal(import_svg_path('M-20000 0A20000 20000 0 1 1 20000 0').count(),17)
    assert_equal(import_svg_path('M-1000000 0A1000000 1000000 0 1 1 1000000 0').count(),33)
    for radius in [10000,20000,1000000]:
        var half = import_svg_path(String('M',-radius,' 0A',radius,' ',radius,' 0 1 1 ',radius,' 0'))
        assert_true(conic_error(half,0,0,Float64(radius),Float64(radius)) < SVG_IMPORT_ARC_MAX_ERROR)
    for text in ['M0 0A1 1 45 0 1 1 1','M0 0A1 1 0 1 1 1 1','M0 0A1 1 0 0 1 1.5 1.5',
                 'M0 0A1 1 0 0 1 1.99999999999999 0','M0 0A-1 1 0 0 1 1 1','M0 0A1 1 0 0 0 2 2']:
        assert_true(import_svg_path(text).count() >= 2)
    for text in ['M0 0A1 1 0 2 1 1 1','M0 0A1 1 0 1 2 1 1','M0 0A1 1 1e11 1 0 1 1',
                 'M-1e12 0A1e12 1e12 0 1 1 1e12 0',
                 'M1000000 0A1000000 1000000 0 0 1 0 1000000.00009']:
        rejection(text)
    print('axis conic PASS dot knots=',dot.count(),' radial_error=',dot_error,
          ' world_error_policy=',SVG_IMPORT_ARC_MAX_ERROR,' adaptive4/8/16/32/64 and general arcs')
    for text in ['','M0 0','L0 0L1 1','M0 0Z','M0 0L1 1M2 2L3 3',
                 'M,0 0L1 1','M0,,0L1 1','M0 0L1 1,','M0 0L1e 1','M0 0Lnan 1','M0 0L1e999 1',
                 'M0 0L1 1ZL2 2','M0 0L1 1ZZ','M0 0L1','M0 0L1e13 0','M0 0L1 1;']:
        rejection(text)
    var bad = False
    try:
        _ = import_svg_path('M0 0L1 1L2 2',filled=True)
    except:
        bad = True
    assert_true(bad)
    bad = False
    try:
        _ = import_svg_path('M167 315a3 3 0 1 1 6 0a3 3 0 1 1 -6 0Z',max_knots=4)
    except:
        bad = True
    assert_true(bad)
    bad = False
    try:
        _ = import_svg_path('M0 0L1 1L2 2',max_knots=2)
    except:
        bad = True
    assert_true(bad)
    bad = False
    try:
        _ = import_svg_path('M0 0L1 1',max_bytes=3)
    except:
        bad = True
    assert_true(bad)
    bad = False
    try:
        _ = SvgImportTransform(2,0,0,3,0,0).stroke_scale()
    except:
        bad = True
    assert_true(bad)
    var long = String('M0 0')
    for i in range(65535):
        long += String('L',i+1,' ',i&1)
    var tick = external_call["clock",Int]()
    var stress = import_svg_path(long)
    var elapsed = external_call["clock",Int]()-tick
    assert_equal(stress.count(),65536)
    print('portable SVG path PASS M/L/H/V/C/S/Q/T/Z absolute/relative/repeats, caps/rejections; 65536 knots ',
          long.byte_length(),' bytes ',elapsed,' us CPU')
    tick = external_call["clock",Int]()
    var conic_knots = 0
    for _ in range(10000):
        var mark = import_svg_path('M167 315a3 3 0 1 1 6 0a3 3 0 1 1 -6 0Z',filled=True)
        conic_knots += mark.count()
    elapsed = external_call["clock",Int]()-tick
    assert_equal(conic_knots,40000)
    print('portable 10000 dots ',elapsed,' us CPU; 40000 editable knots; exact frame restore/edit PASS')


def convert(var input: String, var output: String) raises:
    var count = external_call["moxi_svg_import_test_load",Int](input.as_c_string_span().ptr())
    if count < 0:
        raise Error('Native ordinary SVG rejected')
    var stream = SvgStream(FileSink(output),compact_integrals=True,max_bytes=64*1024*1024)
    stream.begin_page(external_call["moxi_svg_import_test_page",Float64](Int(0)),
                      external_call["moxi_svg_import_test_page",Float64](Int(1)))
    var total = 0
    for i in range(count):
        var length = external_call["moxi_svg_import_test_length",Int](i)
        var bytes = List[UInt8]()
        bytes.resize(length,0)
        var info = List[Float64]()
        info.resize(9,0)
        external_call["moxi_svg_import_test_copy",NoneType](i,bytes.unsafe_ptr(),info.unsafe_ptr())
        var text = String(unsafe_from_utf8=bytes[:])
        var path = import_svg_path(text,SvgImportTransform(info[3],info[4],info[5],info[6],info[7],info[8]),info[1] == 1)
        total += path.count()
        if total > 1000000:
            raise Error('SVG import total author knot cap')
        var cursor = BezierSvgCursor(path,UInt32(info[2]),info[0],info[1] == 1)
        while not cursor.advance(stream,path,256):
            pass
    stream.finish_page()
    external_call["moxi_svg_import_test_release",NoneType]()
    print('Foundation + portable import accepted paths=',count,' knots=',total)


def main() raises:
    var args = argv()
    if len(args) == 4 and args[1] == '--convert':
        convert(args[2],args[3])
    else:
        contracts()
