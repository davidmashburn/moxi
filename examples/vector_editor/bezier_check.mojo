"""Editable cubic contracts and bounded resource/performance experiments.

Build: mojo build -O3 -I src examples/vector_editor/bezier_check.mojo -o /tmp/moxi-bezier-check
"""
from std.collections import List
from std.math import sin, cos, sqrt
from std.memory import bitcast
from std.sys import size_of, argv
from std.testing import assert_true, assert_equal
from std.ffi import external_call
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierKind, BezierKnot, BezierPath, BezierSplit, BezierSegment, BezierFlattenCursor, BezierSvgCursor, bezier_bounds, flatten_bezier, bezier_frame_bytes, bezier_frame_length, encode_bezier, decode_bezier
from moxi_vector.svg_stream import SvgByteSink, SvgStream, SvgStreamState
from moxi_vector.bezier import BezierHitState, BezierHitCursor, bezier_hit, bezier_fill_valid
from moxi_vector.fill import fill_contains


struct MemorySink(SvgByteSink):
    var text: String
    var short: Int
    var fail_at: Int
    var accepted: Int

    def __init__(out self, short: Int = 2147483647, fail_at: Int = 2147483647):
        self.text = String()
        self.short = short
        self.fail_at = fail_at
        self.accepted = 0

    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        var n = min(len(data),min(self.short,self.fail_at-self.accepted))
        if n <= 0:
            return -1
        self.text += String(unsafe_from_utf8=data[:n])
        self.accepted += n
        return n


def same(a: BezierKnot, b: BezierKnot) raises:
    assert_equal(bitcast[DType.uint64](a.x),bitcast[DType.uint64](b.x))
    assert_equal(bitcast[DType.uint64](a.y),bitcast[DType.uint64](b.y))
    assert_equal(bitcast[DType.uint64](a.in_x),bitcast[DType.uint64](b.in_x))
    assert_equal(bitcast[DType.uint64](a.in_y),bitcast[DType.uint64](b.in_y))
    assert_equal(bitcast[DType.uint64](a.out_x),bitcast[DType.uint64](b.out_x))
    assert_equal(bitcast[DType.uint64](a.out_y),bitcast[DType.uint64](b.out_y))
    assert_true(a.outgoing == b.outgoing)


def arch() raises -> BezierPath:
    var path = BezierPath()
    path.append_line(0,0)
    path.append_cubic(0,100,100,100,100,0)
    return path^


def bernstein(s: BezierSegment, t: Float64) -> InkVertex:
    var u = 1-t
    if s.kind == BezierKind.LINE:
        return InkVertex(u*s.p0.x+t*s.p3.x,u*s.p0.y+t*s.p3.y,0)
    return InkVertex(u*u*u*s.p0.x+3*u*u*t*s.p1.x+3*u*t*t*s.p2.x+t*t*t*s.p3.x,
                     u*u*u*s.p0.y+3*u*u*t*s.p1.y+3*u*t*t*s.p2.y+t*t*t*s.p3.y,0)


def distance(p: InkVertex, a: InkVertex, b: InkVertex) -> Float64:
    var dx = b.x-a.x
    var dy = b.y-a.y
    var length = dx*dx+dy*dy
    var t: Float64 = 0
    if length > 0:
        t = max(0.0,min(1.0,((p.x-a.x)*dx+(p.y-a.y)*dy)/length))
    dx = p.x-a.x-t*dx
    dy = p.y-a.y-t*dy
    return sqrt(dx*dx+dy*dy)


def sampled_error(path: BezierPath, points: List[InkVertex], samples: Int = 2048) raises -> Float64:
    var maximum: Float64 = 0
    for i in range(path.segment_count()):
        var segment = path.segment(i)
        for j in range(samples+1):
            var p = bernstein(segment,Float64(j)/Float64(samples))
            var best: Float64 = 1e100
            for k in range(1,len(points)):
                best = min(best,distance(p,points[k-1],points[k]))
            maximum = max(maximum,best)
    return maximum


def smoke() raises:
    var path = arch()
    var bounds = bezier_bounds(path,4)
    assert_true(abs(bounds.x0+2) < 1e-9)
    assert_true(abs(bounds.x1-102) < 1e-9)
    assert_true(abs(bounds.y1-77) < 1e-9)
    var a = path.knot(0)
    var b = path.knot(1)
    var original = path.segment(0)
    var token = path.split(0,0.37)
    var split0 = path.segment(0)
    var split1 = path.segment(1)
    for i in range(1001):
        var t = Float64(i)/1000
        var expected = bernstein(original,t)
        var actual = bernstein(split0,t/0.37) if t <= 0.37 else bernstein(split1,(t-0.37)/0.63)
        assert_true(abs(expected.x-actual.x) < 1e-11 and abs(expected.y-actual.y) < 1e-11)
    assert_true(path.undo_split(token))
    same(a,path.knot(0))
    same(b,path.knot(1))
    var points = flatten_bezier(path,0.25,1,4)
    var error = sampled_error(path,points)
    assert_true(error <= 0.25)
    var frame = encode_bezier(path)
    assert_equal(bezier_frame_bytes(path),len(frame))
    assert_equal(bezier_frame_length(frame),len(frame))
    var decoded = decode_bezier(frame)
    same(a,decoded.knot(0))
    same(b,decoded.knot(1))
    var stream = SvgStream(MemorySink(),chunk_bytes=64,compact_integrals=True)
    stream.begin_page(200,200)
    var writer = BezierSvgCursor(path,UInt32(0xFEDCBA80),4)
    while not writer.advance(stream,path,1):
        pass
    stream.finish_page()
    assert_true(stream.sink.text.find('C0 100 100 100 100 0') >= 0)
    print('smoke: points=',len(points),' sampled_error=',error,' frame=',len(frame),' knot_bytes=',size_of[BezierKnot]())


def fixture(kind: Int) raises -> BezierPath:
    var path = BezierPath()
    if kind == 0:
        path.append_line(20,200)
        path.append_cubic(20,20,220,20,220,200)
    elif kind == 1:
        path.append_line(20,20)
        path.append_line(220,20)
        path.append_line(220,220)
        path.append_line(20,220)
        path.set_closed(True)
    elif kind == 2:
        path.append_knot(BezierKnot(128,200,228,20,28,20,BezierKind.CUBIC))
        path.set_closed(True)
    elif kind == 3:
        path.append_line(20,128)
        path.append_cubic(380,128,-100,128,220,128)
    elif kind == 4:
        path.append_line(20,128)
        path.append_cubic(220,20,20,20,128,128)
        path.append_cubic(236,236,36,236,236,128)
    elif kind == 5:
        path.append_line(30,30)
        path.append_line(220,220)
        path.append_cubic(220,30,30,220,220,30)
        path.append_line(30,220)
        path.set_closed(True)
    elif kind == 6:
        path.append_line(128.123456789,128.567891234)
    elif kind == 7:
        path.append_line(30,30)
        path.append_cubic(30,30,30,30,30,30)
        path.append_line(220,30)
        path.append_line(220,220)
    elif kind == 8:
        path.append_knot(BezierKnot(128,128,28,228,228,28,BezierKind.CUBIC))
        path.set_closed(True)
    elif kind == 9:
        path.append_line(30,128)
        path.append_cubic(30,128.0000001,220,127.9999999,220,128)
    else:
        path.append_line(128.123456789,128.567891234)
        path.set_closed(True)
    return path^


def shape_contracts() raises:
    var measurements = List[Float64]()
    for kind in range(11):
        var path = fixture(kind)
        var author = encode_bezier(path)
        var bounds = bezier_bounds(path)
        for i in range(path.segment_count()):
            var segment = path.segment(i)
            for j in range(4097):
                var p = bernstein(segment,Float64(j)/4096)
                assert_true(bounds.x0 <= p.x and p.x <= bounds.x1)
                assert_true(bounds.y0 <= p.y and p.y <= bounds.y1)
        var cursor = BezierFlattenCursor(path,error_px=0.1,zoom=8,width=6)
        while not cursor.advance(path,7):
            assert_true(cursor.last_work <= 7)
        assert_true(cursor.last_work <= 7)
        assert_true(cursor.max_error <= 0.1/8)
        assert_true(cursor._stack.capacity() <= 32)
        var points = cursor.take()
        var measured: Float64 = 0
        if path.segment_count() > 0:
            measured = sampled_error(path,points,4096)
            assert_true(measured <= 0.1/8+1e-10)
        if len(points) > 0:
            assert_equal(points[0].x,path.knot(0).x)
            assert_equal(points[0].y,path.knot(0).y)
            var last = path.knot(0 if path.closed else path.count()-1)
            assert_equal(points[len(points)-1].x,last.x)
            assert_equal(points[len(points)-1].y,last.y)
        var after = encode_bezier(path)
        assert_equal(len(author),len(after))
        for i in range(len(author)):
            assert_equal(author[i],after[i])
        measurements.append(measured)
        print('shape=',kind,' knots=',path.count(),' flat=',len(points),' work=',cursor.work,' measured=',measured,' bound=',cursor.max_error)
    # Original single-knot closed cubic: splitting updates both handles on the
    # shared anchor; undo restores both original controls, including their bits.
    for kind in range(11):
        var path = fixture(kind)
        for segment in range(path.segment_count()):
            var before = encode_bezier(path)
            var original = path.segment(segment)
            var token = path.split(segment,0.25)
            var left = path.segment(segment)
            var right = path.segment(segment+1)
            for i in range(257):
                var t = Float64(i)/256
                var expected = bernstein(original,t)
                var actual = bernstein(left,t/0.25) if t <= 0.25 else bernstein(right,(t-0.25)/0.75)
                assert_true(abs(expected.x-actual.x) < 1e-10 and abs(expected.y-actual.y) < 1e-10)
            assert_true(not path.delete_knot(token.inserted)) if original.kind == BezierKind.CUBIC else assert_true(True)
            assert_true(path.undo_split(token))
            var after = encode_bezier(path)
            for i in range(len(before)):
                assert_equal(before[i],after[i])
    # Shape-preserving line deletion excludes corners and retrace excursions.
    var line = BezierPath()
    line.append_line(0,0)
    line.append_line(5,0)
    line.append_line(10,0)
    assert_true(line.delete_knot(1))
    assert_equal(line.count(),2)
    assert_true(not line.delete_knot(0))
    line.append_line(5,5)
    assert_true(not line.delete_knot(1))
    assert_true(line.delete_knot(1,False))
    var reversal = BezierPath()
    reversal.append_line(0,0)
    reversal.append_line(10,0)
    reversal.append_line(5,0)
    assert_true(not reversal.delete_knot(1))
    var stale = arch()
    var token = stale.split(0,0.5)
    stale.set_knot(0,stale.knot(0))
    assert_true(not stale.undo_split(token))
    print('shape/split/delete contracts PASS')


def rejected(data: List[UInt8], max_bytes: Int = 4194304, max_knots: Int = 65536) raises:
    var failed = False
    try:
        _ = decode_bezier(data,max_bytes=max_bytes,max_knots=max_knots)
    except:
        failed = True
    assert_true(failed)


def checksum(mut data: List[UInt8]):
    var value: UInt64 = 14695981039346656037
    for i in range(len(data)):
        if i < 24 or i >= 32:
            value = (value ^ UInt64(data[i]))*1099511628211
    for i in range(8):
        data[24+i] = UInt8((value >> UInt64(8*i)) & 255)


def codec_contracts() raises:
    var source = BezierPath()
    source.append_knot(BezierKnot(-0.0,0.0,0.0,-0.0,1.2345678901234567,2.5,BezierKind.CUBIC))
    source.append_knot(BezierKnot(100,200,99,201,100,-0.0))
    source.set_closed(True)
    var encoded = encode_bezier(source)
    assert_equal(len(encoded),130)
    var decoded = decode_bezier(encoded)
    assert_true(decoded.closed)
    for i in range(source.count()):
        same(source.knot(i),decoded.knot(i))
    # Every byte mutation and truncation is detected, including all header and
    # checksum fields. Input and existing source remain untouched on failure.
    for size in range(len(encoded)):
        var short = List[UInt8]()
        for i in range(size):
            short.append(encoded[i])
        rejected(short)
    for index in range(len(encoded)):
        var bad = encoded.copy()
        bad[index] ^= 1
        rejected(bad)
    rejected(encoded,max_bytes=len(encoded)-1)
    rejected(encoded,max_knots=1)
    # Recompute checksum to independently exercise structural/finiteness gates.
    var bad = encoded.copy()
    bad[32] = 8
    checksum(bad)
    rejected(bad)
    bad = encoded.copy()
    for i in range(8):
        bad[33+i] = UInt8((UInt64(0x7ff8000000000000) >> UInt64(8*i)) & 255)
    checksum(bad)
    rejected(bad)
    bad = encoded.copy()
    bad[12] = 255
    checksum(bad)
    rejected(bad)
    bad = encoded.copy()
    bad[10] = 2
    checksum(bad)
    var alternate = decode_bezier(bad)
    assert_true(not alternate.closed and alternate.even_odd)
    bad[10] = 4
    checksum(bad)
    rejected(bad)
    var joined = List[UInt8]()
    joined.append(42)
    for byte in encoded:
        joined.append(byte)
    for byte in encoded:
        joined.append(byte)
    var first = decode_bezier(joined,1)
    var second = decode_bezier(joined,1+bezier_frame_length(joined,1))
    same(first.knot(0),second.knot(0))
    var empty = BezierPath()
    var empty_bytes = encode_bezier(empty)
    var empty_result = decode_bezier(empty_bytes)
    assert_equal(empty_result.count(),0)
    assert_equal(len(empty_bytes),32)
    print('codec PASS: bit-exact handles/signed-zero, all ',len(encoded),' byte flips and truncations, structure, caps, concatenated frames')


def limit_contracts() raises:
    var path = arch()
    for kind in range(4):
        var cursor = BezierFlattenCursor(path,error_px=0.000001,max_points=2 if kind == 0 else 600000,
                                        max_depth=0 if kind == 1 else 24,max_work=1 if kind == 2 else 2000000)
        if kind == 3:
            path.set_knot(0,path.knot(0))
        var failed = False
        try:
            while not cursor.advance(path,3):
                assert_true(cursor.last_work <= 3)
        except:
            failed = True
        assert_true(failed)
        failed = False
        try:
            _ = cursor.take()
        except:
            failed = True
        assert_true(failed)
    var huge = BezierPath()
    huge.append_line(1e12,1e12)
    huge.append_cubic(1e12,1e12-100,1e12-100,1e12,1e12-100,1e12-100)
    var guarded = BezierFlattenCursor(huge,error_px=0.25,zoom=1e6)
    var failed = False
    try:
        while not guarded.advance(huge,256):
            pass
    except:
        failed = True
    assert_true(failed)
    # A straight zero-error cubic has an exactly coincident geometric locus.
    var straight = BezierPath()
    straight.append_line(0,0)
    straight.append_cubic(0,0,10,0,10,0)
    var exact_line = flatten_bezier(straight,0)
    assert_equal(len(exact_line),2)
    var capped = BezierPath(2)
    capped.append_line(0,0)
    capped.append_line(1,1)
    failed = False
    try:
        capped.append_line(2,2)
    except:
        failed = True
    assert_true(failed)
    var invalid = BezierKnot.anchor(Float64(1)/Float64(0),0)
    failed = False
    try:
        capped.set_knot(0,invalid)
    except:
        failed = True
    assert_true(failed)
    # Unused line handles must not widen bounds or affect active geometry.
    var unused = BezierPath()
    unused.append_knot(BezierKnot(0,0,-1e12,1e12,1e12,-1e12))
    unused.append_line(10,0)
    var line_box = bezier_bounds(unused)
    assert_true(abs(line_box.x0) < 1e-10 and abs(line_box.y1) < 1e-10)
    print('limits PASS: points/depth/work/revision/numeric-precision/knot/finite')


def numeric_contracts() raises:
    var state: UInt64 = 41
    for _ in range(256):
        var coordinates = SIMD[DType.float64,8](0)
        for i in range(8):
            state = state*6364136223846793005+1442695040888963407
            coordinates[i] = (Float64(state >> 12)/4503599627370496.0-0.5)*2e12
        var path = BezierPath()
        path.append_line(coordinates[0],coordinates[1])
        path.append_cubic(coordinates[2],coordinates[3],coordinates[4],coordinates[5],coordinates[6],coordinates[7])
        var bounds = bezier_bounds(path)
        var s = path.segment(0)
        for i in range(1025):
            var point = bernstein(s,Float64(i)/1024)
            assert_true(bounds.x0 <= point.x <= bounds.x1 and bounds.y0 <= point.y <= bounds.y1)
        var token = path.split(0,0.0000001)
        assert_equal(path.knot(0).x,coordinates[0])
        assert_equal(path.knot(2).x,coordinates[6])
        assert_true(path.undo_split(token))
    var tiny = BezierPath()
    tiny.append_line(0,0)
    tiny.append_line(1e-250,0)
    tiny.append_line(0,1e-250)
    tiny.set_closed(True)
    assert_true(bezier_fill_valid(tiny))
    assert_true(bezier_hit(tiny,1e-251,1e-251,filled=True) == BezierHitState.HIT)
    var points = flatten_bezier(tiny,0)
    assert_equal(len(points),4)
    print('numeric PASS: 256 extreme-coordinate cubics x1025 bound samples, tiny exact orientation, endpoint preservation')


def giant_limit() raises:
    var path = BezierPath()
    path.append_line(0,0)
    path.append_cubic(0,1e11,1e11,1e11,1e11,0)
    var before = external_call["clock",Int]()
    var cursor = BezierFlattenCursor(path,max_depth=30)
    var failed = False
    var bursts = List[Int]()
    try:
        var done = False
        while not done:
            var tick = external_call["clock",Int]()
            done = cursor.advance(path,512)
            bursts.append(external_call["clock",Int]()-tick)
            assert_true(cursor.last_work <= 512)
    except:
        failed = True
    var elapsed = external_call["clock",Int]()-before
    assert_true(failed)
    assert_equal(cursor.point_count(),600000)
    assert_true(cursor.work <= 2000000)
    failed = False
    try:
        _ = cursor.take()
    except:
        failed = True
    assert_true(failed)
    sort(bursts)
    print('GIANT burst512_med=',bursts[len(bursts)//2],' p95=',bursts[(len(bursts)-1)*95//100],
          ' max=',bursts[len(bursts)-1])
    print('GIANT point-cap PASS points=',cursor.point_count(),' capacity_B=',cursor._points.capacity()*Int(size_of[InkVertex]()),
          ' work=',cursor.work,' elapsed_us=',elapsed,' author_knots=',path.count())


struct FileSink(SvgByteSink):
    var fd: Int32
    def __init__(out self, var path: String) raises:
        self.fd = external_call["creat",Int32](path.as_c_string_span().ptr(),UInt32(384))
        if self.fd < 0:
            raise Error('Bezier artifact create failed')
    def __deinit__(deinit self):
        if self.fd >= 0:
            _ = external_call["close",Int32](self.fd)
    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        return external_call["write",Int](Int(self.fd),data.unsafe_ptr(),len(data))


def artifacts(directory: String) raises:
    for kind in range(11):
        var path = fixture(kind)
        var encoded = encode_bezier(path)
        var binary = FileSink(String(directory,'/',kind,'.bez'))
        var offset = 0
        while offset < len(encoded):
            var n = binary.write(encoded[offset:])
            if n <= 0:
                raise Error('Bezier artifact binary write failed')
            offset += n
        var queries = FileSink(String(directory,'/',kind,'.hits'))
        for filled in range(2):
            for iy in range(32):
                for ix in range(32):
                    var x = 3.125+8*Float64(ix)
                    var y = 4.75+8*Float64(iy)
                    var hit = bezier_hit(path,x,y,0.0 if filled == 1 else 3.5,filled == 1)
                    var line = String(filled,',',x,',',y,',',hit.value,'\n')
                    var bytes = line.as_bytes()
                    var position = 0
                    while position < len(bytes):
                        var n = queries.write(bytes[position:])
                        if n <= 0:
                            raise Error('Bezier query artifact write failed')
                        position += n
        for filled in range(2):
            var filename = String(directory,'/',kind,'-',filled)
            var exact = SvgStream(FileSink(String(filename,'-exact.svg')),chunk_bytes=256,compact_integrals=True)
            exact.begin_page(256,256)
            var writer = BezierSvgCursor(path,UInt32(0xF0349580),width=7,filled=filled == 1,offset_x=3.125,offset_y=-2.5)
            while not writer.advance(exact,path,2):
                pass
            exact.finish_page()
            var points = flatten_bezier(path,error_px=0.02,zoom=4,width=7)
            var flat = SvgStream(FileSink(String(filename,'-flat.svg')),chunk_bytes=256,exact=True,compact_integrals=True)
            flat.begin_page(256,256)
            flat._emit('<g transform="translate(3.125 -2.5)">')
            if filled == 1:
                flat._emit('<path fill="#f03495" fill-rule="nonzero" opacity="0.5019607843137255" d="')
                for i in range(len(points)):
                    flat._emit(String('M' if i == 0 else 'L',flat._xy(points[i].x,points[i].y,True)))
                flat._emit('Z"/>')
            else:
                _ = flat.append_mark(points,UInt32(0xF0349580))
            flat._emit('</g>')
            flat.finish_page()


def svg_contracts() raises:
    for kind in range(11):
        var path = fixture(kind)
        for filled in range(2):
            var short = SvgStream(MemorySink(short=3),chunk_bytes=64,compact_integrals=True)
            var whole = SvgStream(MemorySink(),chunk_bytes=64,compact_integrals=True)
            short.begin_page(256,256)
            whole.begin_page(256,256)
            var a = BezierSvgCursor(path,UInt32(0xFEDCBA80),7,filled == 1,3.125,-2.5)
            var b = BezierSvgCursor(path,UInt32(0xFEDCBA80),7,filled == 1,3.125,-2.5)
            while not a.advance(short,path,1):
                assert_true(a.last_segments <= 1)
            while not b.advance(whole,path,4096):
                pass
            short.finish_page()
            whole.finish_page()
            assert_equal(short.sink.text,whole.sink.text)
            assert_true(short.sink.text.find('rgb(254,220,186)') >= 0)
            assert_true(short.sink.text.find('opacity="0.5019607843137255"') >= 0)
    var path = arch()
    for kind in range(3):
        var stream = SvgStream(MemorySink(fail_at=70 if kind == 0 else 2147483647),
                               chunk_bytes=64,max_bytes=70 if kind == 1 else 100000)
        stream.begin_page(256,256)
        var cursor = BezierSvgCursor(path,UInt32(0x123456ff),4)
        if kind == 2:
            path.set_knot(0,path.knot(0))
        var failed = False
        try:
            while not cursor.advance(stream,path,1):
                pass
            stream.finish_page()
        except:
            failed = True
        assert_true(failed)
        assert_true(stream.state == SvgStreamState.FAILED)
    print('SVG PASS: exact controls, unsigned color, opacity, fills, moves, short writes, byte caps, failures, revision')


struct CountSink(SvgByteSink):
    var count: Int
    def __init__(out self):
        self.count = 0
    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        self.count += len(data)
        return len(data)


def fixed(path: BezierPath, divisions: Int) -> List[InkVertex]:
    var result = List[InkVertex]()
    if path.count() == 0:
        return result^
    var first = path._knots[0]
    result.append(InkVertex(first.x,first.y,7))
    for i in range(path.segment_count()):
        var segment = path._segment(i)
        var count = divisions if segment.kind == BezierKind.CUBIC else 1
        for j in range(1,count+1):
            var p = bernstein(segment,Float64(j)/Float64(count))
            p.width = 7
            result.append(p)
    return result^


def sort(mut values: List[Int]):
    for i in range(1,len(values)):
        var value = values[i]
        var j = i
        while j > 0 and values[j-1] > value:
            values[j] = values[j-1]
            j -= 1
        values[j] = value


def stress(kind: Int, count: Int) raises -> BezierPath:
    var path = BezierPath()
    path.append_line(20,128)
    for i in range(count):
        var x = 20+Float64(i)*8
        if kind == 0:
            var a = Float64(i)*0.39269908169872414
            var b = a+0.39269908169872414
            path.append_cubic(x+8.0/3,128+8*sin(a)+8*cos(a)*0.39269908169872414/3,
                              x+16.0/3,128+8*sin(b)-8*cos(b)*0.39269908169872414/3,
                              x+8,128+8*sin(b))
        elif kind == 1:
            path.append_cubic(x+80,20,x-80,236,x+8,128)
        else:
            path.append_line(x+8,128)
    return path^


def benchmarks() raises:
    # Equal per-segment fixed sampling does unnecessary work on straight parts
    # yet has no scale/error guarantee near cusps and high curvature.
    for kind in range(6):
        var path = fixture(kind)
        for divisions in range(3):
            var n = 8 << divisions
            var points = fixed(path,n)
            print('FIXED shape=',kind,' per_cubic=',n,' points=',len(points),
                  ' sampled_error=',sampled_error(path,points,8192))
    for kind in range(3):
        var count = 10000 if kind == 0 else (1000 if kind == 1 else 65535)
        var path = stress(kind,count)
        var start = external_call["clock",Int]()
        var cursor = BezierFlattenCursor(path,error_px=0.25,zoom=8,width=7)
        var bursts = List[Int]()
        var done = False
        while not done:
            var before = external_call["clock",Int]()
            done = cursor.advance(path,512)
            bursts.append(external_call["clock",Int]()-before)
            assert_true(cursor.last_work <= 512)
        var flatten_us = external_call["clock",Int]()-start
        var points = cursor.take()
        var point_capacity = points.capacity()*Int(size_of[InkVertex]())
        sort(bursts)
        start = external_call["clock",Int]()
        var fixed_points = fixed(path,16)
        var fixed_us = external_call["clock",Int]()-start
        start = external_call["clock",Int]()
        var bounds = bezier_bounds(path,7)
        var bounds_us = external_call["clock",Int]()-start
        start = external_call["clock",Int]()
        var frame = encode_bezier(path)
        var encode_us = external_call["clock",Int]()-start
        start = external_call["clock",Int]()
        var restored = decode_bezier(frame)
        var decode_us = external_call["clock",Int]()-start
        assert_equal(restored.count(),path.count())
        start = external_call["clock",Int]()
        var svg = SvgStream(CountSink(),chunk_bytes=4096,compact_integrals=True)
        svg.begin_page(1000000,256)
        var writer = BezierSvgCursor(path,UInt32(0xFA318780),7)
        while not writer.advance(svg,path,256):
            assert_true(writer.last_segments <= 256)
        svg.finish_page()
        var svg_us = external_call["clock",Int]()-start
        print('BENCH kind=',kind,' knots=',path.count(),' knot_capacity_B=',path._knots.capacity()*Int(size_of[BezierKnot]()),
              ' flat=',len(points),' flat_capacity_B=',point_capacity,' flat_us=',flatten_us,' work=',cursor.work,
              ' burst512_med=',bursts[len(bursts)//2],' p95=',bursts[(len(bursts)-1)*95//100],' max=',bursts[len(bursts)-1],
              ' fixed16=',len(fixed_points),' fixed_us=',fixed_us,' bounds_us=',bounds_us,
              ' frame_B=',len(frame),' encode_us=',encode_us,' decode_us=',decode_us,
              ' svg_B=',svg.sink.count,' svg_us=',svg_us,' xmax=',bounds.x1)


def hit_contracts() raises:
    var path = arch()
    assert_true(bezier_hit(path,0,0) == BezierHitState.HIT)
    assert_true(bezier_hit(path,50,75) == BezierHitState.UNRESOLVED)
    assert_true(bezier_hit(path,50,76,1) == BezierHitState.UNRESOLVED)
    assert_true(bezier_hit(path,50,76,1.1) == BezierHitState.HIT)
    assert_true(bezier_hit(path,50,76,0.9) == BezierHitState.MISS)
    assert_true(bezier_hit(path,50,30,filled=True) == BezierHitState.HIT)
    assert_true(bezier_hit(path,50,0,filled=True) == BezierHitState.HIT)
    assert_true(bezier_hit(path,50,-1,filled=True) == BezierHitState.MISS)
    var total = 0
    var unresolved = 0
    var visits = 0
    for kind in range(11):
        var source = fixture(kind)
        var points = flatten_bezier(source,error_px=0.001)
        var valid = bezier_fill_valid(source)
        for iy in range(24):
            for ix in range(24):
                var x = 3.125+10.5*Float64(ix)
                var y = 4.75+10.5*Float64(iy)
                var p = InkVertex(x,y,0)
                var minimum: Float64 = 1e100
                for i in range(1,len(points)):
                    minimum = min(minimum,distance(p,points[i-1],points[i]))
                if len(points) == 1:
                    minimum = distance(p,points[0],points[0])
                for filled in range(2):
                    var query = BezierHitCursor(source,x,y,0.0 if filled == 1 else 3.5,filled == 1)
                    while not query.advance(source,3):
                        assert_true(query.last_work <= 3)
                    assert_true(query.last_work <= 3)
                    visits += query.work
                    total += 1
                    if query.result == BezierHitState.UNRESOLVED:
                        unresolved += 1
                        continue
                    var expected = fill_contains(points,x,y) if filled == 1 else minimum <= 3.5
                    if filled == 1 and not valid:
                        expected = False
                    # Independent dense-polyline distance/winding is a sampled
                    # oracle; skip its own small approximation boundary band.
                    if abs(minimum-(0.0 if filled == 1 else 3.5)) > 0.002:
                        assert_true((query.result == BezierHitState.HIT) == expected)
    var capped = BezierHitCursor(path,50,74,max_depth=0)
    assert_true(capped.advance(path))
    assert_true(capped.result == BezierHitState.UNRESOLVED)
    var late_area = BezierPath()
    late_area.append_line(0,0)
    late_area.append_line(10,0)
    late_area.append_cubic(10,100,100,100,100,0)
    var limited = BezierHitCursor(late_area,50,50,filled=True,max_work=1)
    assert_true(limited.advance(late_area))
    assert_true(limited.result == BezierHitState.UNRESOLVED)
    capped = BezierHitCursor(path,50,75,max_work=1)
    assert_true(capped.advance(path))
    assert_true(capped.result == BezierHitState.UNRESOLVED)
    var changed = BezierHitCursor(path,50,20)
    path.set_closed(True)
    var failed = False
    try:
        _ = changed.advance(path)
    except:
        failed = True
    assert_true(failed)
    print('queries PASS: ',total,' sampled-reference queries unresolved=',unresolved,' work=',visits,
          ' + deliberate tangent/depth/work/revision cases')


def main() raises:
    var args = argv()
    if len(args) == 3 and args[1] == '--artifacts':
        artifacts(args[2])
        return
    if len(args) == 2 and args[1] == '--giant':
        giant_limit()
        return
    smoke()
    shape_contracts()
    codec_contracts()
    limit_contracts()
    svg_contracts()
    hit_contracts()
    numeric_contracts()
    benchmarks()
    print('bezier contracts passed')
