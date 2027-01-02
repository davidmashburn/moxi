"""Bounded whole-document SVG round-trip and failure-injection checks."""
from std.collections import List
from std.testing import assert_true, assert_equal
from std.memory import bitcast
from std.math import sin
from std.ffi import external_call
from std.time import perf_counter_ns
from std.sys import argv
from moxi_vector.gradient import Gradient
from moxi_vector.bezier import BezierPath
from moxi_vector.studio import PathPaint
from moxi_vector.sized_svg import SizedDrawingSvg, SizePhase
from moxi_vector.svg_editable import encode_editable_ink, _base64
from moxi_vector.ink import InkVertex
from moxi.pixel_curves import PixelCurves
from moxi.pixel_levels import PixelLevels, LevelRange
from moxi.pixel_mixer import MixRow, PixelMixer
from moxi.pixel_effects import PixelEffects, PixelEffect, LayerEffects, NEGATIVE, TEMPERATURE
from moxi.pixel_temperature import PixelTemperature
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_tiles import MAX_SIDE, TILE_BYTES
from moxi_vector.studio import MAX_LAYERS
from moxi_vector.pixel_table import MAX_NAME_BYTES
from moxi_vector.drawing_svg import DRAWING_SVG_FIXED_BURST_BYTES
from moxi_vector.studio import PixelOrigin
from moxi.compositing import BlendMode
from moxi_vector.studio import Studio, Mark, LayerStyle, plain_svg
from moxi_vector.svg_stream import SvgByteSink, SvgStream, SvgMarkCursor
from moxi_vector.same_paint import SamePaintScan
from moxi_vector.drawing_svg import _Base64Writer, DrawingSvgSource, DrawingSvgLimits, DrawingSvgEncoder, DrawingSvgDecoder, DrawingSvgProjection, DrawingSvgPhase, DrawingSvgDocument

struct MemorySink(SvgByteSink):
    var text: String
    var short_limit: Int
    def __init__(out self, short_limit: Int = 17):
        self.text = String()
        self.short_limit = short_limit
    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        var n = min(len(data),self.short_limit)
        self.text += String(from_utf8_lossy=data[:n])
        return n

struct MemorySource(DrawingSvgSource):
    var text: String
    var position: Int
    var short_limit: Int
    def __init__(out self, var text: String, short_limit: Int = 7):
        self.text = text^
        self.position = 0
        self.short_limit = short_limit
    def read(mut self, data: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var bytes = self.text.as_bytes()
        var n = min(len(data),min(self.short_limit,len(bytes)-self.position))
        for i in range(n):
            data[i] = bytes[self.position+i]
        self.position += n
        return n

def wrapped_metadata() raises:
    # Cross every line ending and padding length, even when a single
    # little-endian field straddles a line or the sink only takes a prefix.
    var invalid: List[String] = ["=AAA","A=AA","AA=A","AB==","AAB=","AAA!","AAA"]
    for quartet in invalid:
        var malformed = DrawingSvgDecoder[MemorySource](MemorySource(String(quartet)))
        var failed = False
        try:
            _ = malformed._byte()
        except:
            failed = True
        assert_true(failed)
    var data = List[UInt8]()
    for n in range(257):
        var expected = _base64(data,512)
        var stream = SvgStream[MemorySink](MemorySink(5),max_bytes=max(1,expected.byte_length()),chunk_bytes=64)
        var writer = _Base64Writer()
        var offset = 0
        while offset < n:
            var count = min(n-offset,8)
            var word: UInt64 = 0
            for i in range(count):
                word |= UInt64(data[offset+i])<<UInt64(i*8)
            writer.put(stream,word,count)
            offset += count
        writer.finish(stream)
        stream.flush()
        assert_equal(stream.sink.text,expected)
        assert_equal(stream.accepted,expected.byte_length())
        assert_equal(stream.accepted,stream.delivered)
        var chunks: List[Int] = [1,75,76,77,78,8192]
        for chunk in chunks:
            var reader = DrawingSvgDecoder[MemorySource](MemorySource(String(expected),chunk))
            reader.expected_bytes = n
            for i in range(n):
                assert_equal(reader._byte(),data[i])
            assert_equal(reader.raw_index,reader.raw_count)
            assert_equal(reader.checksum,writer.checksum)
            if n:
                reader.verifier.sink.reader.expect("\n")
            assert_equal(reader.verifier.sink.reader.next(),-1)
        data.append(UInt8((n*179+61)&255))


def minimal() raises:
    var studio = Studio()
    var points: List[InkVertex] = [InkVertex(10.25,20,4),InkVertex(40,60,5),InkVertex(70,20,8)]
    studio.append_mark(Mark(points^,0x12345680))
    var stream = SvgStream[MemorySink](MemorySink(),chunk_bytes=64)
    var writer = DrawingSvgEncoder(studio,128,128)
    while not writer.advance(stream,studio,2,1):
        assert_true(writer.last_points<=2)
        assert_true(writer.last_marks<=1)
    var source = MemorySource(String(stream.sink.text))
    var reader = DrawingSvgDecoder[MemorySource](source^)
    while not reader.advance(2,1):
        assert_true(reader.last_points<=2)
        assert_true(reader.last_marks<=1)
    var result = reader.take()
    assert_equal(len(result.studio.marks),1)
    assert_equal(result.studio.marks[0].color,UInt32(0x12345680))
    for i in range(3):
        assert_equal(bitcast[DType.uint64](result.studio.marks[0].points[i].x),bitcast[DType.uint64](studio.marks[0].points[i].x))
        assert_equal(bitcast[DType.uint64](result.studio.marks[0].points[i].y),bitcast[DType.uint64](studio.marks[0].points[i].y))
        assert_equal(bitcast[DType.uint64](result.studio.marks[0].points[i].width),bitcast[DType.uint64](studio.marks[0].points[i].width))
    print("minimal roundtrip PASS",stream.sink.text.byte_length())

struct CountSink(SvgByteSink):
    var bytes: Int
    var calls: Int
    var largest: Int
    var fail_after: Int
    def __init__(out self, fail_after: Int = -1):
        self.bytes = 0
        self.calls = 0
        self.largest = 0
        self.fail_after = fail_after
    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        self.calls += 1
        self.largest = max(self.largest,len(data))
        if self.fail_after>=0 and self.bytes+len(data)>self.fail_after:
            return -1
        self.bytes += len(data)
        return len(data)

struct FileSink(SvgByteSink):
    var fd: Int32
    def __init__(out self, var path: String) raises:
        self.fd = external_call["creat",Int32](path.as_c_string_span().ptr(),UInt32(384))
        if self.fd<0:
            raise Error("test output open failed")
    def __deinit__(deinit self):
        if self.fd>=0:
            _ = external_call["close",Int32](self.fd)
    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        return external_call["write",Int](Int(self.fd),data.unsafe_ptr(),len(data))
    def close(mut self) raises:
        if self.fd>=0:
            var result = external_call["close",Int32](self.fd)
            self.fd = -1
            if result != 0:
                raise Error("test close failed")

struct FileSource(DrawingSvgSource):
    var fd: Int32
    var short_limit: Int
    var calls: Int
    def __init__(out self, var path: String, short_limit: Int = 8192) raises:
        self.fd = external_call["open",Int32](path.as_c_string_span().ptr(),Int32(0))
        if self.fd<0:
            raise Error("test input open failed")
        self.short_limit = short_limit
        self.calls = 0
    def __deinit__(deinit self):
        if self.fd>=0:
            _ = external_call["close",Int32](self.fd)
    def read(mut self, data: Span[UInt8, MutAnyOrigin]) raises -> Int:
        self.calls += 1
        return external_call["read",Int](Int(self.fd),data.unsafe_ptr(),min(self.short_limit,len(data)))

struct BadSource(DrawingSvgSource):
    var mode: Int
    def __init__(out self, mode: Int):
        self.mode = mode
    def read(mut self, data: Span[UInt8, MutAnyOrigin]) raises -> Int:
        if self.mode == 0:
            return -1
        if self.mode == 1:
            return len(data)+1
        raise Error("test read exception")

def cpu() -> Int:
    return external_call["clock",Int]()

def vertices(n: Int, pressure: Bool = False, shift: Float64 = 0) -> List[InkVertex]:
    var result = List[InkVertex](capacity=n)
    for i in range(n):
        result.append(InkVertex(12+Float64(i)*0.004+shift,60+sin(Float64(i)*0.08)*20,
                               1+Float64(i%17)*0.25 if pressure else Float64(5)))
    return result^

def encoded(studio: Studio, max_points: Int = 256, max_marks: Int = 64) raises -> String:
    var stream = SvgStream[MemorySink](MemorySink(31),chunk_bytes=127)
    var writer = DrawingSvgEncoder(studio,256,192)
    while not writer.advance(stream,studio,max_points,max_marks):
        assert_true(writer.last_points<=max_points and writer.last_marks<=max_marks)
    assert_true(writer.last_points<=max_points and writer.last_marks<=max_marks)
    assert_equal(stream.delivered,stream.accepted)
    assert_true(stream.max_buffered<=127)
    return String(stream.sink.text)

def decoded(text: String, short_limit: Int = 7) raises -> DrawingSvgDocument:
    var reader = DrawingSvgDecoder[MemorySource](MemorySource(String(text),short_limit))
    while not reader.advance(19,3):
        assert_true(reader.last_points<=19 and reader.last_marks<=3)
    assert_true(reader.last_points<=19 and reader.last_marks<=3)
    return reader.take()

def plain(studio: Studio) raises -> String:
    var stream = SvgStream[MemorySink](MemorySink(127),exact=True,compact_integrals=True)
    stream.begin_page(256,192)
    # Independent host-style projection loop, rather than the new cursor.
    for layer in range(len(studio.layers)):
        var style = studio.layers[layer].style
        if not style.visible:
            continue
        stream.begin_layer(layer,style.opacity)
        for position in range(len(studio.layers[layer].slots)):
            var slot = studio.layers[layer].slots[position]
            ref mark = studio.marks[slot]
            if mark.hidden:
                continue
            var offset = studio.offset(slot)
            var cursor = SvgMarkCursor(len(mark.points),mark.color,offset.x,offset.y,mark.filled)
            while not cursor.advance(stream,mark.points,256):
                pass
        stream.end_layer()
    stream.finish_page()
    return String(stream.sink.text)

def index_of(text: String, needle: String) -> Int:
    var a = text.as_bytes()
    var b = needle.as_bytes()
    for i in range(len(a)-len(b)+1):
        var good = True
        for j in range(len(b)):
            if a[i+j] != b[j]:
                good = False
                break
        if good:
            return i
    return -1

def replace_once(text: String, old: String, replacement: String) raises -> String:
    var i = index_of(text,old)
    if i<0:
        raise Error("test replacement missing")
    var bytes = text.as_bytes()
    return String(String(from_utf8_lossy=bytes[:i]),replacement,
                  String(from_utf8_lossy=bytes[i+old.byte_length():]))

def rejected(text: String, limits: DrawingSvgLimits = DrawingSvgLimits(), short_limit: Int = 7) raises:
    var reader = DrawingSvgDecoder[MemorySource](MemorySource(String(text),short_limit),limits)
    var caught = False
    try:
        while not reader.advance(32,4):
            pass
    except:
        caught = True
    assert_true(caught,"invalid SVG accepted")
    assert_true(reader.phase == DrawingSvgPhase.FAILED)
    var exposed = False
    try:
        var document = reader.take()
        exposed = True
    except:
        pass
    assert_true(not exposed,"failed staged document was exposed")
    assert_equal(len(reader._document.studio.marks),0)

def fixture() raises -> Studio:
    var studio = Studio()
    var fill: List[InkVertex] = [InkVertex(20,20,0),InkVertex(180,20,9),InkVertex(180,70,1),
                               InkVertex(85,70,2),InkVertex(85,150,4),InkVertex(20,150,0)]
    studio.append_mark(Mark(fill^,0x20b070c0,0,True))
    studio.append_mark(Mark(vertices(51,True,30),0xff008080))
    var tap: List[InkVertex] = [InkVertex(210,150,17)]
    studio.append_mark(Mark(tap^,0xffffffff))
    var selected: List[Int] = [1]
    assert_true(studio.move_marks(selected,5.125,-3.5))
    studio.marks[2].hidden = True
    var erased: List[Int] = [2]
    studio.finish_erase(erased)
    assert_true(studio.change_layer(0,LayerStyle(True,True,73)))
    assert_true(studio.change_layer(1,LayerStyle(False,True,25)))
    var hidden: List[InkVertex] = [InkVertex(0,0,500)]
    studio.append_mark(Mark(hidden^,0xff00ffff,1))
    assert_true(studio.change_layer(2,LayerStyle(True,False,49)))
    var cusp: List[InkVertex] = [InkVertex(120,110,7),InkVertex(200,150,7),
                               InkVertex(120,110,7),InkVertex(120,110,20),InkVertex(30,170,2)]
    studio.append_mark(Mark(cusp^,0x001040ff,2))
    var crossing: List[InkVertex] = [InkVertex(150,80,0),InkVertex(240,160,0),
                                   InkVertex(150,160,0),InkVertex(240,80,0)]
    studio.append_mark(Mark(crossing^,0xb06000a0,2,True))
    studio.append_mark(Mark(vertices(2),0x01020304,2))
    studio.undo()
    return studio^

def sized_exports() raises:
    var studio = fixture()
    var expected = encoded(studio)
    var exact = expected.byte_length()
    for cap in [exact-1, exact, 256*1024*1024]:
        var output = SvgStream[MemorySink](MemorySink(23), max_bytes=cap)
        var plan = SizedDrawingSvg(studio, 256, 192, cap)
        var failed = False
        var counted = False
        try:
            while not plan.advance(output, studio, 7, 1):
                if plan.measuring():
                    assert_equal(output.accepted, 0)
                if plan.phase == SizePhase.COUNT:
                    counted = True
                    assert_true(plan.counter.value().max_buffered <= 4096)
        except:
            failed = True
        assert_equal(counted, cap <= exact)
        assert_equal(failed, cap < exact)
        if failed:
            assert_true(plan.phase == SizePhase.FAILED)
            assert_equal(output.accepted, 0)
            assert_equal(output.sink.text.byte_length(), 0)
        else:
            assert_equal(output.sink.text, expected)
            assert_equal(plan.expected_bytes, exact if counted else -1)
    var output = SvgStream[MemorySink](MemorySink(), max_bytes=exact)
    for budget in [0, 4097]:
        var invalid = SizedDrawingSvg(studio, 256, 192, exact)
        var refused = False
        try:
            _ = invalid.advance(output, studio, budget)
        except:
            refused = True
        assert_true(refused and invalid.phase == SizePhase.FAILED and output.accepted == 0)
    var job = SizedDrawingSvg(studio, 256, 192, exact)
    while job.phase != SizePhase.COUNT:
        assert_true(not job.advance(output, studio))
    studio.revision += 1
    var rejected = False
    try:
        _ = job.advance(output, studio)
    except:
        rejected = True
    assert_true(rejected and job.phase == SizePhase.FAILED and output.accepted == 0)
    print("PASS bounded SVG measurement, exact/one-short caps, small job bypass, stale revision")


def check_visible(studio: Studio) raises:
    var stream = SvgStream[MemorySink](MemorySink(13),chunk_bytes=97,exact=True,compact_integrals=True)
    stream.begin_page(256,192)
    var projection = DrawingSvgProjection()
    while not projection.advance(stream,studio,1,1):
        pass
    assert_equal(plain_svg(studio,256,192),stream.sink.text)


def invalid_plain(studio: Studio) raises:
    var failed = False
    try:
        _ = plain_svg(studio,256,192)
    except:
        failed = True
    assert_true(failed)


def mixed_plain() raises:
    var studio = fixture()
    var ink = plain_svg(studio,256,192)
    var line = BezierPath()
    line.append_line(20,35)
    line.append_cubic(38,82,80,27,115,62)
    var slot = len(studio.marks)
    studio.append_curve(line^,0x13ec8380,2,2)
    studio.undo()
    assert_equal(plain_svg(studio,256,192),ink)
    studio.redo()
    var slots: List[Int] = [slot]
    assert studio.move_marks(slots,5,-7)
    assert studio.move_layer(2,0)
    check_visible(studio)
    var visible = plain_svg(studio,256,192)
    assert index_of(visible,'id="layer3"') < index_of(visible,'id="layer1"')
    assert index_of(visible,'id="layer2"') < 0
    assert index_of(visible,'rgb(19,236,131)') >= 0
    assert index_of(visible,'M20 35C38 82 80 27 115 62') >= 0
    studio.marks[slot].curve = 100
    invalid_plain(studio)
    var broken = Studio()
    broken.append_mark(Mark(vertices(2),0xABCDEF80))
    broken.marks[0].points.clear()
    invalid_plain(broken)
    var frame = BezierPath()
    frame.append_line(15,15)
    frame.append_line(150,15)
    frame.append_line(120,90)
    frame.set_closed(True)
    var clipped = Studio()
    clipped.append_curve(frame^,0x224488ff,1,0,filled=True)
    var content = Studio()
    content.append_mark(Mark(vertices(32,True),0xABCDEF80))
    clipped.draw_inside(0,content^)
    clipped.marks[0].hidden = True
    check_visible(clipped)
    assert index_of(plain_svg(clipped,256,192),'<clipPath') >= 0


def translated_selection() raises:
    var studio = Studio()
    var line = BezierPath()
    line.append_line(20,35)
    line.append_cubic(38,82,80,27,115,62)
    studio.append_curve(line^,0x13ec8380,2,0)
    assert_true(studio.move_marks([0],5.125,-7))
    var expected = studio.bounds(0)
    var loaded = decoded(encoded(studio,1,1),1)
    for whole in [False, True]:
        var scan = SamePaintScan(loaded.studio,0x13ec8380,1,whole_layer=whole)
        assert_true(scan.advance(loaded.studio,1,1,1))
        var result = scan.take_result(loaded.studio,1)
        assert_equal(len(result.slots),1)
        assert_equal(result.bounds.x0,expected.x0)
        assert_equal(result.bounds.y0,expected.y0)
        assert_equal(result.bounds.x1,expected.x1)
        assert_equal(result.bounds.y1,expected.y1)


def dual_paint() raises:
    var studio = Studio()
    var p = BezierPath()
    p.append_line(20,20)
    p.append_line(100,20)
    p.append_line(50,100)
    p.set_closed(True)
    studio.append_curve(p^,0x01020380,12,0,False,True)
    var legacy = encoded(studio)
    var style = PathPaint(0x01020380,12,True,0xFF889940)
    studio.set_path_paint(0,style)
    var text = encoded(studio,1,1)
    assert index_of(text,'fill-opacity=') >= 0 and index_of(text,'stroke-opacity=') >= 0
    assert index_of(text,'stroke="rgb(255,136,153)"') >= 0
    var restored = decoded(text,1)
    assert restored.studio.path_paint(0) == style and encoded(restored.studio) == text
    style.ramp = Gradient(0xEE0011FF,50,25,63,81)
    studio.set_path_paint(0,style)
    var gradient = encoded(studio,1,1)
    var opened = decoded(gradient,1)
    assert opened.studio.path_paint(0) == style and encoded(opened.studio) == gradient
    style.ramp = Gradient(0xEE0011FF,50,25,63,81,True,32,-14)
    studio.set_path_paint(0,style)
    var radial = encoded(studio,1,1)
    check_visible(studio)
    assert index_of(radial,'<radialGradient') >= 0
    var disk = decoded(radial,1)
    assert disk.studio.path_paint(0) == style and encoded(disk.studio) == radial
    rejected(replace_once(radial,'matrix(13','matrix(14'))
    studio.undo()
    assert encoded(studio) == gradient
    rejected(replace_once(gradient,'rgb(238,0,17)','rgb(238,1,17)'))
    studio.undo()
    assert encoded(studio) == text
    rejected(replace_once(text,'rgb(255,136,153)','rgb(255,136,152)'))
    studio.undo()
    assert legacy == encoded(studio)


def roundtrips() raises:
    var studio = fixture()
    var tinted = fixture()
    assert tinted.change_layer(0,LayerStyle(True,True,73,BlendMode.MULTIPLY))
    assert tinted.change_layer(1,LayerStyle(False,True,25,BlendMode.COLOR))
    assert tinted.move_layer(2,0)
    var colors = encoded(tinted,1,1)
    assert index_of(colors,'mix-blend-mode:multiply') >= 0
    assert index_of(colors,'mix-blend-mode:color') < 0
    var reopened = decoded(colors,1)
    assert reopened.studio.layers[1].style.mode == BlendMode.COLOR
    assert encoded(reopened.studio) == colors
    rejected(replace_once(colors,"mix-blend-mode:multiply","mix-blend-mode:screen"))
    var text = encoded(studio,7,2)
    var result = decoded(text,1)
    assert_equal(result.width,Float64(256))
    assert_equal(result.height,Float64(192))
    assert_equal(len(result.studio.layers),3)
    assert_equal(result.studio.current_layer,studio.current_layer)
    assert_equal(len(result.studio.history),0)
    assert_equal(len(result.studio.undone),0)
    assert_equal(len(result.studio.marks),5)
    assert_true(not result.studio.active)
    var dst = 0
    for src in range(len(studio.marks)):
        if studio.marks[src].hidden:
            continue
        ref a = studio.marks[src]
        ref b = result.studio.marks[dst]
        assert_equal(a.color,b.color)
        assert_equal(a.filled,b.filled)
        assert_equal(a.layer,b.layer)
        assert_true(studio.offset(src) == result.studio.offset(dst))
        assert_equal(len(a.points),len(b.points))
        for i in range(len(a.points)):
            assert_equal(bitcast[DType.uint64](a.points[i].x),bitcast[DType.uint64](b.points[i].x))
            assert_equal(bitcast[DType.uint64](a.points[i].y),bitcast[DType.uint64](b.points[i].y))
            assert_equal(bitcast[DType.uint64](a.points[i].width),bitcast[DType.uint64](b.points[i].width))
        dst += 1
    for i in range(3):
        assert_true(studio.layers[i].style == result.studio.layers[i].style)
        assert_equal(result.studio.layers[i].visibility.count(),0)
    assert_equal(plain(studio),plain(result.studio))
    assert_equal(encoded(result.studio),text)
    assert_true(index_of(text,'<metadata id="moxi-drawing-v1">')>=0)
    assert_true(index_of(plain(studio),'id="layer2"')<0)
    var output = FileSink("moxi-drawing-editable.svg")
    _ = output.write(text.as_bytes())
    output.close()
    var reference = plain(studio)
    var plain_output = FileSink("moxi-drawing-plain.svg")
    _ = plain_output.write(reference.as_bytes())
    plain_output.close()
    for i in range(len(studio.marks)):
        studio.marks[i].color |= UInt32(255)
    var legacy = plain_svg(studio,256,192)
    var legacy_output = FileSink("moxi-drawing-legacy.svg")
    _ = legacy_output.write(legacy.as_bytes())
    legacy_output.close()
    var opaque = encoded(studio)
    var opaque_output = FileSink("moxi-drawing-opaque.svg")
    _ = opaque_output.write(opaque.as_bytes())
    opaque_output.close()
    var empty = Studio()
    var empty_result = decoded(encoded(empty))
    assert_equal(len(empty_result.studio.marks),0)
    print("layered roundtrip PASS",text.byte_length(),"plain",reference.byte_length())

    rejected(replace_once(text,'rgb(32,176,112)','rgb(31,176,112)'))
    rejected(replace_once(text,'opacity="0.73"','opacity="0.74"'))
    rejected(replace_once(text,'<g xmlns:inkscape=','<g transform="translate(1,0)" xmlns:inkscape='))
    rejected(replace_once(text,'</metadata>','</metadata><image href="https://example.invalid/a"/>'))
    rejected(replace_once(text,'viewBox="0 0 256.0','viewBox="0 0 257.0'))
    rejected(String(text,"x"))
    var bytes = text.as_bytes()
    for i in range(0,text.byte_length(),max(1,text.byte_length()//100)):
        rejected(String(from_utf8_lossy=bytes[:i]))
    for i in range(max(0,text.byte_length()-20),text.byte_length()):
        rejected(String(from_utf8_lossy=bytes[:i]))
    var metadata_start = index_of(text,'moxi-drawing-v1">\n')+18
    # The third row follows the 64-byte header, so it can be unpacked
    # in bulk. Reject padding, non-alphabet bytes and missing newlines.
    var row = metadata_start+2*77
    for i in range(row,row+77):
        var bad = "=" if i%2 else "!"
        rejected(String(String(from_utf8_lossy=bytes[:i]),bad,
                        String(from_utf8_lossy=bytes[i+1:])),short_limit=8192)
    var sizes: List[Int] = [64,75,76,77,78,128,8192]
    for n in sizes:
        var full = decoded(text,n)
        assert_equal(encoded(full.studio),text)
        rejected(replace_once(text,'opacity="0.73"','opacity="0.74"'),short_limit=n)
        rejected(text,DrawingSvgLimits(max_file_bytes=len(bytes)-1),n)
        rejected(String(text,"x"),short_limit=n)
    for i in range(metadata_start,metadata_start+30):
        var copy = List[UInt8](capacity=len(bytes))
        for j in range(len(bytes)):
            copy.append(UInt8(65) if j == i and bytes[j] != 65 else (UInt8(66) if j == i else bytes[j]))
        rejected(String(from_utf8_lossy=Span(copy)))
    rejected(text,DrawingSvgLimits(max_archive_bytes=100))
    rejected(text,DrawingSvgLimits(max_layers=2))
    rejected(text,DrawingSvgLimits(max_points_per_mark=50))
    rejected(text,DrawingSvgLimits(max_marks=4))
    rejected(text,DrawingSvgLimits(max_file_bytes=text.byte_length()-1))
    print("projection/caps/truncation/metadata rejection PASS")


def masked_editable() raises:
    var studio = Studio()
    studio.add_pixel_layer(65,1)
    studio.begin_pixels(1)
    studio.planes[0].put(0,0,0x1020307F)
    studio.planes[0].put(1,0,0x112233FF)
    studio.planes[0].put(64,0,0xAABBCC80)
    assert studio.commit_pixels()
    studio.move_pixels(1,PixelOrigin(5,7))
    var mask = PixelChannel(65,1,False)
    mask.add(64,0,1)
    var row = List[UInt32](length=64,fill=0)
    row[0] = 128
    mask.add_alpha(0,0,row)
    studio.set_mask(1,LayerMask(ChannelRef(mask^)))
    studio.add_pixel_layer(3,2)
    studio.set_mask(2,LayerMask(ChannelRef(PixelChannel(3,2,False))))
    studio.add_pixel_layer(1,1)
    studio.add_pixel_layer(MAX_SIDE,MAX_SIDE)
    var sparse = PixelChannel(MAX_SIDE,MAX_SIDE,True)
    sparse.add(MAX_SIDE-64,MAX_SIDE-1,UInt64(1) << 63)
    studio.set_mask(4,LayerMask(ChannelRef(sparse^),False))
    # Undo focuses the edited layer. Keep that saved field fixed too.
    studio.current_layer = 1
    var text = encoded(studio,1,1)
    var output = FileSink("moxi-drawing-masks.svg")
    assert output.write(text.as_bytes()) == text.byte_length()
    output.close()
    var result = decoded(text,1)
    ref book = result.studio
    assert not book.cursor and book.pixel_count == 4 and book.pixel_bytes() == studio.pixel_bytes()
    assert book.layers[1].origin == PixelOrigin(5,7)
    assert book.planes[0].sample(1,0) == 0x112233FF
    assert book.planes[0].mask.enabled and book.planes[0].mask.channel.coverage(0,0,0) == 128
    assert book.planes[0].mask.channel.coverage(64,0,0) == 255
    assert book.planes[1].mask.enabled and not book.planes[1].mask.channel.tiles()
    assert not book.planes[2].mask.present()
    assert book.planes[3].mask.present() and not book.planes[3].mask.enabled
    assert book.planes[3].mask.channel.coverage(0,0,0) == 255
    assert not book.planes[3].mask.channel.coverage(MAX_SIDE-1,MAX_SIDE-1,0)
    assert encoded(book) == text
    book.set_mask(1,LayerMask())
    assert encoded(book) != text
    book.undo()
    assert encoded(book) == text
    print("Editable masks, hidden source pixels, mask-only layers and disabled sparse mask passed")


def editable_effects() raises:
    var book = Studio()
    book.add_pixel_layer(2,1)
    book.begin_pixels(1)
    book.planes[0].put(0,0,0x123456FF)
    book.planes[0].put(1,0,0xABCDEF00)
    assert book.commit_pixels()
    var baseline = encoded(book)
    var stack = PixelEffects()
    stack.append(PixelEffect(NEGATIVE,100))
    stack.append(PixelEffect(TEMPERATURE,0,temperature=PixelTemperature(3200,6400),enabled=False))
    var effects = LayerEffects(stack)
    book.set_effects(1,effects,book.revision)
    var text = encoded(book,1,1)
    var output = FileSink("moxi-drawing-effects.svg")
    assert output.write(text.as_bytes()) == text.byte_length()
    output.close()
    var result = decoded(text,1)
    ref copy = result.studio
    assert not copy.cursor and copy.pixel_bytes() == book.pixel_bytes()
    assert copy.planes[0].effects == effects and copy.planes[0].sample(0,0) == 0x123456FF
    assert copy.planes[0].sample(1,0) == 0xABCDEF00
    assert encoded(copy) == text
    copy.set_effects(1,LayerEffects(),copy.revision)
    assert encoded(copy) == baseline
    copy.undo()
    assert encoded(copy) == text
    stack.replace(1,PixelEffect(TEMPERATURE,0,temperature=PixelTemperature(3200,6400)))
    var ordered = LayerEffects(stack)
    copy.set_effects(1,ordered,copy.revision)
    var active = decoded(encoded(copy),1)
    assert active.studio.planes[0].effects == ordered
    stack.move(1,0)
    assert active.studio.planes[0].effects.apply(0x123456FF) != LayerEffects(stack).apply(0x123456FF)
    var controls = PixelEffects()
    var levels = PixelLevels()
    levels.red = LevelRange(low=255,high=0)
    controls.append(PixelEffect(levels))
    var curves = PixelCurves()
    assert curves.green.add(52,117) == 1
    curves.blue.smooth = False
    assert curves.blue.drag(0,0,255) and curves.blue.drag(1,255,0)
    controls.append(PixelEffect(curves))
    var swap = PixelMixer()
    swap.red = MixRow(0,0,100)
    swap.blue = MixRow(100,0,0)
    swap.preserve = True
    controls.append(PixelEffect(swap))
    book.set_effects(1,LayerEffects(controls),book.revision)
    var tones = encoded(book,1,1)
    var fixture = FileSink("moxi-drawing-tones.svg")
    assert fixture.write(tones.as_bytes()) == tones.byte_length()
    fixture.close()
    var restored = decoded(tones,1)
    ref plane = restored.studio.planes[0]
    assert plane.sample(0,0) == 0x123456FF and plane.sample(1,0) == 0xABCDEF00
    assert plane.effects.recipe() == controls and plane.effects.apply(0x123456FF) == 0xA975EDFF
    assert encoded(restored.studio) == tones
    book.undo()
    assert encoded(book) == text
    print("Editable layer effects, disabled temperature, original samples and removal passed")


def named_planes() raises:
    var book = Studio()
    book.add_pixel_layer(1,1)
    var name = String("風")
    while name.byte_length() < MAX_NAME_BYTES:
        name += "x"
    book.layers[1].pixel_name = name.copy()
    book.duplicate_pixels(1)
    book.undo()
    book.redo()
    assert book.layers[2].pixel_name == name
    for i in range(3,MAX_LAYERS):
        book.add_pixel_layer(1,1)
        book.layers[i].pixel_name = name.copy()
    var stream = SvgStream[MemorySink](MemorySink(31),chunk_bytes=127)
    var writer = DrawingSvgEncoder(book,256,192)
    var previous = 0
    while True:
        var done = writer.advance(stream,book,1,1)
        assert stream.accepted-previous <= DRAWING_SVG_FIXED_BURST_BYTES+2048+127
        previous = stream.accepted
        if done:
            break
    var opened = decoded(stream.sink.text)
    for i in range(1,MAX_LAYERS):
        assert opened.studio.layers[i].pixel_name == name
    assert encoded(opened.studio) == stream.sink.text
    for bad in [name+"!",String("x",chr(10)),chr(0xFFFF)]:
        book.layers[1].pixel_name = bad.copy()
        var failed = False
        try:
            _ = encoded(book)
        except:
            failed = True
        assert failed
    print("Editable pixel layer names, duplication and bounded table streaming passed")


def saved_selections() raises:
    var book = Studio()
    book.add_pixel_layer(65,1)
    book.begin_pixels(1)
    book.planes[0].put(64,0,0x123456AB)
    assert book.commit_pixels()
    book.move_pixels(1,PixelOrigin(-4,8))
    var before = encoded(book)
    var whole = ChannelRef(PixelChannel(256,192,True))
    book.save_selection(3,whole,book.revision)
    var without_tiles = decoded(encoded(book),1)
    assert without_tiles.studio.selections.recall(3).coverage(255,191) == 255
    book.undo()
    assert encoded(book) == before
    book.redo()
    var soft = PixelChannel(256,192,False)
    var row = List[UInt32](length=64,fill=0)
    row[1] = 137
    soft.add_alpha(128,70,row)
    soft.add(0,0,1)
    book.save_selection(0,ChannelRef(soft^),book.revision)
    var sparse = PixelChannel(MAX_SIDE,MAX_SIDE,True)
    sparse.add(MAX_SIDE-64,MAX_SIDE-1,UInt64(1) << 63)
    book.save_selection(7,ChannelRef(sparse^),book.revision)
    var mask = PixelChannel(65,1,False)
    mask.add(64,0,1)
    book.set_mask(1,LayerMask(ChannelRef(mask^)))
    var text = encoded(book,1,1)
    var output = FileSink("moxi-drawing-selections.svg")
    assert output.write(text.as_bytes()) == text.byte_length()
    output.close()
    var result = decoded(text,1)
    ref copy = result.studio
    assert not copy.cursor and copy.pixel_count == 1 and copy.selections.count == 3
    assert copy.pixel_bytes() == book.pixel_bytes()
    assert copy.layers[1].origin == PixelOrigin(-4,8)
    assert copy.planes[0].sample(64,0) == 0x123456AB
    assert copy.planes[0].mask.channel.coverage(64,0,0) == 255
    assert copy.selections.recall(0).coverage(129,70) == 137
    assert copy.selections.recall(0).coverage(0,0) == 255
    assert copy.selections.recall(3).coverage(255,191) == 255
    assert copy.selections.recall(7).coverage(MAX_SIDE-1,MAX_SIDE-1) == 0
    assert copy.selections.recall(7).coverage(0,0) == 255
    assert encoded(copy) == text
    copy.save_selection(3,ChannelRef(),copy.revision)
    assert copy.selections.count == 2
    copy.undo()
    assert encoded(copy) == text
    print("Editable selection slots, sparse inverted channel and independent layer mask passed")


def mixed_editable() raises:
    var studio = Studio()
    studio.append_mark(Mark([InkVertex(2,3,1),InkVertex(32,20,5)],0xFF008080,0))
    studio.add_pixel_layer(MAX_SIDE,MAX_SIDE)
    studio.begin_pixels(1)
    # Reverse insertion order, hidden RGB, translated and off-page samples.
    studio.planes[0].put(MAX_SIDE-1,MAX_SIDE-1,0xAB10CD00)
    studio.planes[0].put(0,0,0xFF330080)
    for y in range(64):
        for x in range(64,192):
            studio.planes[0].put(x,y,UInt32(0x12340001+3*x+256*y))
    assert studio.commit_pixels()
    studio.move_pixels(1,PixelOrigin(-17,21))
    var mixed = LayerStyle(True,False,53,BlendMode.MULTIPLY,True)
    assert studio.change_layer(1,mixed)
    studio.add_pixel_layer(17,130)
    studio.add_pixel_layer(65,65)
    studio.begin_pixels(3)
    studio.planes[2].put(64,64,0xFFFFFFFF)
    assert studio.commit_pixels()
    var hidden = LayerStyle(False,True,42,BlendMode.NORMAL,True)
    assert studio.change_layer(3,hidden)
    assert studio.move_layer(1,0)
    # An undone creation owns redo data, outside the saved model.
    studio.add_pixel_layer(16,16)
    studio.undo()
    assert studio.can_redo() and len(studio.planes) == 4
    studio.current_layer = 1
    var text = encoded(studio,1,1)
    var output = FileSink("moxi-drawing-mixed.svg")
    assert output.write(text.as_bytes()) == text.byte_length()
    output.close()
    assert index_of(text,'data:image/png;base64,') >= 0
    var result = decoded(text,1)
    ref book = result.studio
    assert not book.cursor and not book.can_redo()
    assert book.pixel_count == 3 and len(book.planes) == 3
    assert book.current_layer == 1 and book.order.at(0) == 1
    assert book.layers[1].style == mixed and book.layers[3].style == hidden
    assert book.layers[1].origin == PixelOrigin(-17,21)
    assert book.planes[0].sample(0,0) == 0xFF330080
    assert book.planes[0].sample(MAX_SIDE-1,MAX_SIDE-1) == 0xAB10CD00
    assert book.planes[1].height == 130 and not book.planes[1].tile_count()
    assert book.planes[2].sample(64,64) == 0xFFFFFFFF
    assert book.pixel_bytes() == 5*TILE_BYTES and len(book.marks) == 1
    assert_equal(encoded(book),text)
    book.begin_pixels(1)
    book.planes[0].put(0,0,0x33333380)
    assert book.commit_pixels()
    book.undo()
    assert_equal(encoded(book),text)
    book.redo()
    assert book.planes[0].sample(0,0) == 0x33333380
    rejected(replace_once(text,'data:image/png;base64,i','data:image/png;base64,j'))
    rejected(text,DrawingSvgLimits(max_archive_bytes=1024))
    for cap in [text.byte_length()-1,text.byte_length(),256*1024*1024]:
        var stream = SvgStream[MemorySink](MemorySink(),max_bytes=cap)
        var plan = SizedDrawingSvg(studio,256,192,cap)
        var failed = False
        try:
            while not plan.advance(stream,studio,31,2):
                if plan.measuring():
                    assert not stream.accepted
        except:
            failed = True
        assert failed == (cap < text.byte_length())
        if failed:
            assert not stream.accepted
        else:
            assert_equal(stream.sink.text,text)
            assert_equal(plan.expected_bytes,text.byte_length() if cap == text.byte_length() else -1)
    # A huge visible plane on a huge page still takes the counting path.
    # A page-sized backing buffer would be prohibitive in either case.
    var cap = 256*1024*1024
    var large_stream = SvgStream[MemorySink](MemorySink(),max_bytes=cap)
    var sized = SizedDrawingSvg(studio,Float64(MAX_SIDE),Float64(MAX_SIDE),cap)
    while not sized.advance(large_stream,studio):
        if sized.measuring():
            assert not large_stream.accepted
    assert sized.expected_bytes == large_stream.accepted and large_stream.accepted > 0
    var blank = Studio()
    blank.add_pixel_layer(1,1)
    var reopened = decoded(encoded(blank))
    assert reopened.studio.pixel_count == 1 and not reopened.studio.pixel_bytes()
    print("Editable mixed SVG, exact sparse layers, one-byte reads, undo and hard caps passed")


def failures() raises:
    for mode in range(3):
        var reader = DrawingSvgDecoder[BadSource](BadSource(mode))
        var caught = False
        try:
            _ = reader.advance()
        except:
            caught = True
        assert_true(caught)
        assert_true(reader.phase == DrawingSvgPhase.FAILED)
    var studio = fixture()
    var writer = DrawingSvgEncoder(studio,256,192)
    var stream = SvgStream[CountSink](CountSink(100),chunk_bytes=64)
    var caught = False
    try:
        while not writer.advance(stream,studio):
            pass
    except:
        caught = True
    assert_true(caught)
    assert_true(writer.phase == DrawingSvgPhase.FAILED)
    var changed = DrawingSvgEncoder(studio,256,192)
    var target = SvgStream[CountSink](CountSink())
    studio.revision += 1
    caught = False
    try:
        _ = changed.advance(target,studio)
    except:
        caught = True
    assert_true(caught)
    # Invalid upper limits remain invalid even when the source is tiny.
    for mode in range(3):
        var limits = DrawingSvgLimits()
        if mode == 0:
            limits.max_layers = 65
        elif mode == 1:
            limits.max_points_per_mark = 600001
        else:
            limits.max_archive_bytes = 110*1024*1024+1
        caught = False
        try:
            var invalid = DrawingSvgEncoder(studio,256,192,limits)
        except:
            caught = True
        assert_true(caught)
    var capped = DrawingSvgEncoder(studio,256,192,DrawingSvgLimits(max_file_bytes=128))
    var capped_stream = SvgStream[CountSink](CountSink(),chunk_bytes=64)
    caught = False
    try:
        while not capped.advance(capped_stream,studio):
            pass
    except:
        caught = True
    assert_true(caught)
    assert_true(capped_stream.accepted<=128)
    var oversized = Studio()
    oversized.append_mark(Mark(vertices(600001),0xffffffff))
    var oversize_writer = DrawingSvgEncoder(oversized,256,192)
    var oversize_stream = SvgStream[CountSink](CountSink())
    caught = False
    try:
        _ = oversize_writer.advance(oversize_stream,oversized)
    except:
        caught = True
    assert_true(caught)
    assert_equal(oversize_stream.accepted,0)
    print("source/sink/revision/hard caps/failure propagation PASS")


def open_benchmark(marks: Int, points: Int) raises:
    var path = String("moxi-open-",marks,".svg")
    var start = perf_counter_ns()
    var reader = DrawingSvgDecoder[FileSource](FileSource(path^))
    var projection_ns = 0
    var done = False
    while not done:
        var projecting = reader.phase == DrawingSvgPhase.PROJECTION
        var tick = perf_counter_ns()
        done = reader.advance(4096,4096)
        if projecting:
            projection_ns += perf_counter_ns()-tick
    var reads = reader.verifier.sink.reader.source.calls
    var result = reader.take()
    var elapsed = perf_counter_ns()-start
    assert_equal(len(result.studio.marks),marks)
    assert_equal(len(result.studio.marks[marks-1].points),points)
    print("open",marks,points,reads,projection_ns//1000,elapsed//1000)


def benchmark_drawing(marks: Int, points: Int) raises -> Studio:
    var book = Studio()
    for i in range(marks):
        var path = List[InkVertex](capacity=points)
        for k in range(points):
            path.append(InkVertex(Float64((i+k)%1000),Float64(i%700),4))
        book.append_mark(Mark(path^,0x456789FF))
    return book^


def open_fixture(marks: Int, points: Int) raises:
    var book = benchmark_drawing(marks,points)
    var cap = 256*1024*1024
    var stream = SvgStream[FileSink](FileSink(String("moxi-open-",marks,".svg")),max_bytes=cap)
    var plan = SizedDrawingSvg(book,1024,768,cap)
    while not plan.advance(stream,book,512,128):
        pass
    stream.sink.close()
    assert_equal(stream.delivered,plan.expected_bytes)


def save_benchmark(marks: Int, points: Int) raises:
    var book = benchmark_drawing(marks,points)
    # Match the editor’s slice and time budgets without host I/O or frame waits.
    var cap = 256*1024*1024
    var stream = SvgStream[CountSink](CountSink(),max_bytes=cap)
    var start = perf_counter_ns()
    var plan = SizedDrawingSvg(book,1024,768,cap)
    var count_ns = 0
    var model_ns = 0
    var slices = 0
    var turns = 0
    var done = False
    while not done:
        turns += 1
        var tick = perf_counter_ns()
        for _ in range(32):
            var before = perf_counter_ns()
            var counting = plan.measuring()
            var model = plan.encoder.phase == DrawingSvgPhase.MODEL
            done = plan.advance(stream,book,512,128)
            slices += 1
            var now = perf_counter_ns()
            if counting:
                count_ns += now-before
            if model:
                model_ns += now-before
            if done or now-tick >= 2_000_000:
                break
    var elapsed = perf_counter_ns()-start
    assert_equal(stream.accepted,stream.sink.bytes)
    assert_equal(stream.accepted,plan.expected_bytes)
    print("save",marks,points,stream.accepted,slices,turns,count_ns//1000,model_ns//1000,elapsed//1000)


def benchmark(mark_count: Int, points_per_mark: Int, pressure: Bool) raises:
    var studio = Studio()
    for i in range(mark_count):
        studio.append_mark(Mark(vertices(points_per_mark,pressure,Float64(i%100)),UInt32(0x45678980)))
    var start = cpu()
    var stream = SvgStream[FileSink](FileSink("moxi-drawing-large.svg"),chunk_bytes=8192)
    var writer = DrawingSvgEncoder(studio,512,256)
    var bursts = List[Int]()
    while True:
        var before = cpu()
        var done = writer.advance(stream,studio,256,64)
        bursts.append(cpu()-before)
        assert_true(writer.last_points<=256 and writer.last_marks<=64)
        if done:
            break
    stream.sink.close()
    var encoded_us = cpu()-start
    start = cpu()
    var reader = DrawingSvgDecoder[FileSource](FileSource("moxi-drawing-large.svg",1031))
    while not reader.advance(256,64):
        assert_true(reader.last_points<=256 and reader.last_marks<=64)
    var reads = reader.verifier.sink.reader.source.calls
    var result = reader.take()
    var decoded_us = cpu()-start
    assert_equal(len(result.studio.marks),mark_count)
    assert_equal(len(result.studio.marks[0].points),points_per_mark)
    assert_equal(bitcast[DType.uint64](result.studio.marks[mark_count-1].points[points_per_mark-1].width),
                 bitcast[DType.uint64](studio.marks[mark_count-1].points[points_per_mark-1].width))
    var plain_stream = SvgStream[CountSink](CountSink(),chunk_bytes=8192,exact=True,compact_integrals=True)
    plain_stream.begin_page(512,256)
    var projection = DrawingSvgProjection()
    start = cpu()
    while not projection.advance(plain_stream,studio,256,64):
        pass
    var plain_us = cpu()-start
    for i in range(1,len(bursts)):
        var value = bursts[i]
        var j = i
        while j>0 and bursts[j-1]>value:
            bursts[j] = bursts[j-1]
            j -= 1
        bursts[j] = value
    print("BENCH marks",mark_count,"points",points_per_mark,"pressure",pressure,
          "file",stream.accepted,"model",writer.archive_bytes,"plain",plain_stream.accepted,
          "encode_us",encoded_us,"decode_us",decoded_us,"plain_us",plain_us,
          "burst_med/p95/max_us",bursts[len(bursts)//2],bursts[len(bursts)*95//100],bursts[len(bursts)-1],
          "reader_calls",reads,"buffers",stream.max_buffered,reader.verifier.max_buffered)


def compare_buffered() raises:
    var studio = Studio()
    for i in range(1000):
        studio.append_mark(Mark(vertices(100,False,Float64(i%100)),0x45678980))
    var start = cpu()
    var buffered = plain(studio)
    var buffered_us = cpu()-start
    start = cpu()
    var per_mark = String('<svg xmlns="http://www.w3.org/2000/svg">\n')
    for i in range(len(studio.marks)):
        ref source = studio.marks[i]
        var mark = encode_editable_ink(source.points,source.color)
        per_mark += mark.fragment(i)
    per_mark += '</svg>\n'
    print("COMPARE buffered canonical",buffered.byte_length(),"cpu_us",buffered_us,
          "previous per-mark editable",per_mark.byte_length(),"cpu_us",cpu()-start)


def main() raises:
    var args = argv()
    if len(args)>1 and args[1] == "--compare":
        compare_buffered()
        return
    if len(args)>2 and args[1] == "--reject":
        for i in range(2,len(args)):
            var reader = DrawingSvgDecoder[FileSource](FileSource(args[i],97))
            var failed = False
            try:
                while not reader.advance(3,1):
                    pass
            except:
                failed = True
            assert failed and reader.phase == DrawingSvgPhase.FAILED, args[i]
            assert not reader._document.studio.pixel_bytes(), args[i]
        return
    if len(args)>2 and args[1] == "--load":
        var reader = DrawingSvgDecoder[FileSource](FileSource(args[2],97))
        while not reader.advance():
            pass
        var document = reader.take()
        print("loaded",len(document.studio.marks))
        return
    if len(args)>1 and args[1] == "--save":
        print("save marks points_per_mark bytes slices turns measuring_us model_us total_us")
        save_benchmark(1,600000)
        save_benchmark(800000,2)
        return
    if len(args)>1 and args[1] == "--open-fixtures":
        open_fixture(1,600000)
        open_fixture(800000,2)
        return
    if len(args)>1 and args[1] == "--open-bench":
        open_benchmark(1,600000)
        open_benchmark(800000,2)
        return
    if len(args)>1 and args[1] == "--bench":
        benchmark(1000,100,False)
        benchmark(1000,100,True)
        benchmark(1,600000,False)
        benchmark(1,100000,True)
        benchmark(100000,1,False)
        return
    wrapped_metadata()
    minimal()
    sized_exports()
    translated_selection()
    dual_paint()
    mixed_plain()
    editable_effects()
    named_planes()
    saved_selections()
    masked_editable()
    mixed_editable()
    roundtrips()
    failures()
    print("drawing_svg checks PASS")
