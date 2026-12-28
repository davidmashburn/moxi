"""Bounded author-metadata codec tests; --inkscape adds actual CLI XML/raster tests."""
from std.collections import List
from std.math import sin, cos
from std.memory import bitcast
from std.python import Python
from std.sys import argv
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.svg_ink import svg_ink
from moxi_vector.svg_editable import EditableSvgLimits, encode_editable_ink, recover_editable_ink, _put, _base64, _checksum


def fixture(shape: Int, count: Int = 32) -> List[InkVertex]:
    var result = List[InkVertex](capacity=count)
    if shape == 0:
        result.append(InkVertex(40,40,8))
        return result^
    for i in range(count):
        var t = Float64(i)/Float64(max(1,count-1))
        var x = 20+t*170
        var y = 70+sin(t*8)*20
        var width: Float64 = 6
        if shape == 2:
            width = 1+10*t
        elif shape == 3:
            x = 100+sin(t*6.283185307179586)*50
            y = 100+cos(t*6.283185307179586)*50
            width = 2+sin(t*12)*sin(t*12)*8
        elif shape == 4:
            x = 50+Float64(i%2)*0.0000001
            y = 50
            width = 1+Float64(i%7)
        elif shape == 5:
            x = 30+abs(t-0.5)*200
            y = 180
            width = 3+8*t
        result.append(InkVertex(x,y,width))
    if shape == 6:
        result[0].x = bitcast[DType.float64](UInt64(0x8000000000000000))
        result[0].width = bitcast[DType.float64](UInt64(1))
        result[1].y = 0.12345678901234567
    return result^


def equal_bits(a: List[InkVertex], b: List[InkVertex]) raises:
    assert_equal(len(a),len(b))
    for i in range(len(a)):
        assert_equal(bitcast[DType.uint64](a[i].x),bitcast[DType.uint64](b[i].x))
        assert_equal(bitcast[DType.uint64](a[i].y),bitcast[DType.uint64](b[i].y))
        assert_equal(bitcast[DType.uint64](a[i].width),bitcast[DType.uint64](b[i].width))


def contracts() raises:
    for shape in range(7):
        var sample = fixture(shape)
        var color = UInt32(0xffaabb80)+UInt32(shape)
        var envelope = encode_editable_ink(sample,color)
        assert_equal(envelope.fallback,svg_ink(sample,color))
        var recovered = recover_editable_ink(envelope.payload,envelope.checksum,envelope.fallback)
        equal_bits(sample,recovered.points)
        assert_equal(color,recovered.color)
        var column = 0
        for byte in envelope.payload.as_bytes():
            if byte == 10:
                assert_true(column <= 76)
                column = 0
            else:
                column += 1
        assert_equal(column,0)
        assert_true(envelope.fragment(shape).byte_length() <= 2*1024*1024)
    var sample = fixture(2)
    var envelope = encode_editable_ink(sample,0x8090a0ff)
    for mutation in range(9):
        var failed = False
        try:
            if mutation == 0:
                _ = recover_editable_ink(envelope.payload+"!",envelope.checksum,envelope.fallback)
            elif mutation == 1:
                _ = recover_editable_ink("AAAA",envelope.checksum,envelope.fallback)
            elif mutation == 2:
                _ = recover_editable_ink(envelope.payload,"0000000000000000",envelope.fallback)
            elif mutation == 3:
                _ = recover_editable_ink(envelope.payload,envelope.checksum,envelope.fallback+" ")
            elif mutation == 4:
                _ = recover_editable_ink(envelope.payload,envelope.checksum,envelope.fallback,version=2)
            elif mutation == 5:
                _ = recover_editable_ink(envelope.payload,envelope.checksum,envelope.fallback,encoding="other")
            elif mutation == 6:
                _ = recover_editable_ink(envelope.payload,envelope.checksum,envelope.fallback,limits=EditableSvgLimits(max_points=2))
            elif mutation == 7:
                _ = recover_editable_ink(envelope.payload,envelope.checksum,envelope.fallback,limits=EditableSvgLimits(max_metadata_bytes=32))
            else:
                _ = recover_editable_ink(envelope.payload,envelope.checksum,envelope.fallback,limits=EditableSvgLimits(max_fragment_bytes=128))
        except:
            failed = True
        assert_true(failed)
    # Structurally valid, freshly checksummed hostile scalar/header records.
    for mutation in range(7):
        var bytes = List[UInt8]()
        _put(bytes,0x3149584d,4)
        _put(bytes,1,2)
        _put(bytes,UInt64(mutation == 4),2)
        _put(bytes,0xffffffff,4)
        _put(bytes,UInt64(2 if mutation == 5 else 1),4)
        var x: UInt64 = 0
        var width = bitcast[DType.uint64](Float64(3))
        if mutation == 0:
            x = 0x7ff0000000000000
        elif mutation == 1:
            x = 0x7ff8000000000001
        elif mutation == 2:
            width = bitcast[DType.uint64](Float64(-1))
        elif mutation == 3:
            x = bitcast[DType.uint64](Float64(1e13))
        elif mutation == 6:
            width = bitcast[DType.uint64](Float64(1e7))
        _put(bytes,x,8)
        _put(bytes,0,8)
        _put(bytes,width,8)
        var failed = False
        try:
            _ = recover_editable_ink(_base64(bytes,4096),_checksum(bytes),envelope.fallback)
        except:
            failed = True
        assert_true(failed)
    for color_case in range(3):
        var color = UInt32(0xffffffff)
        if color_case == 1:
            color = 0
        elif color_case == 2:
            color = 0x800000ff
        var encoded = encode_editable_ink(sample,color)
        var recovered = recover_editable_ink(encoded.payload,encoded.checksum,encoded.fallback)
        assert_equal(recovered.color,color)
    var too_many = fixture(2,4097)
    var failed = False
    try:
        _ = encode_editable_ink(too_many,0xffffffff)
    except:
        failed = True
    assert_true(failed)
    var invalid = fixture(2)
    invalid[0].x = Float64(1)/Float64(0)
    failed = False
    try:
        _ = encode_editable_ink(invalid,0xffffffff)
    except:
        failed = True
    assert_true(failed)
    print("PASS exact Float64/color recovery 7 shapes, fallback identity, 76-column text; 18 bounds/corruption/nonfinite rejections")


def benchmark() raises:
    for pressure in range(2):
        var sample = fixture(1+pressure)
        var plain_bytes = 0
        var editable_bytes = 0
        var t0 = perf_counter_ns()
        for _ in range(1000):
            var fallback = svg_ink(sample,0x8090a080)
            plain_bytes += fallback.byte_length()
        var t1 = perf_counter_ns()
        for i in range(1000):
            var encoded = encode_editable_ink(sample,0x8090a080)
            editable_bytes += encoded.fragment(i).byte_length()
        var t2 = perf_counter_ns()
        var encoded = encode_editable_ink(sample,0x8090a080)
        for _ in range(1000):
            var recovered = recover_editable_ink(encoded.payload,encoded.checksum,encoded.fallback)
            assert_equal(len(recovered.points),32)
        var t3 = perf_counter_ns()
        print("BENCH pressure=",pressure," strokes=1000 points=32 plain_bytes=",plain_bytes," editable_bytes=",editable_bytes,
              " plain_ms=",Float64(t1-t0)/1e6," encode_ms=",Float64(t2-t1)/1e6," recover_ms=",Float64(t3-t2)/1e6)
    var large = fixture(2,4096)
    var t0 = perf_counter_ns()
    var encoded = encode_editable_ink(large,0xff008080)
    var recovered = recover_editable_ink(encoded.payload,encoded.checksum,encoded.fallback)
    equal_bits(large,recovered.points)
    print("BOUND points=4096 metadata_bytes=",encoded.payload.byte_length()," fallback_bytes=",encoded.fallback.byte_length(),
          " fragment_bytes=",encoded.fragment(0).byte_length()," encode_recover_ms=",Float64(perf_counter_ns()-t0)/1e6)


def inkscape_checks() raises:
    var sys = Python.import_module("sys")
    sys.dont_write_bytecode = True
    sys.path.insert(0,"examples/vector_editor")
    var adapter = Python.import_module("svg_editable_validate")
    var header = String('<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">\n')
    var page = header.copy()
    var plain = header.copy()
    for shape in range(7):
        var sample = fixture(shape)
        var encoded = encode_editable_ink(sample,UInt32(0xff008080)+UInt32(shape))
        page += encoded.fragment(shape)
        plain += encoded.fallback
    page += "</svg>\n"
    plain += "</svg>\n"
    var records = adapter.inkscape_roundtrip(page)
    assert_equal(Int(records.__len__()),7)
    for shape in range(7):
        var record = records[shape]
        var restored = recover_editable_ink(String(record["payload"]),String(record["checksum"]),String(record["fallback"]))
        var sample = fixture(shape)
        equal_bits(sample,restored.points)
        assert_equal(restored.color,UInt32(0xff008080)+UInt32(shape))
    _ = adapter.adapter_checks(page)
    _ = adapter.raster_check(page,plain)
    _ = adapter.parser_bounds(page)
    var edited = adapter.edited_records(page)
    assert_equal(Int(edited.__len__()),4)
    for i in range(4):
        var edit = edited[i]
        var failed = False
        try:
            _ = recover_editable_ink(String(edit["payload"]),String(edit["checksum"]),String(edit["fallback"]))
        except:
            failed = True
        assert_true(failed)
    # Geometry, paint and metadata changes remain syntactically well-formed XML;
    # the core must reject them rather than trusting the namespace alone.
    var builtins = Python.import_module("builtins")
    var record = records[2]
    var fallback = String(record["fallback"])
    var changed = String(builtins.str(record["fallback"]).replace("rgb(255,0,128)","rgb(254,0,128)"))
    assert_true(changed != fallback)
    var failed = False
    try:
        _ = recover_editable_ink(String(record["payload"]),String(record["checksum"]),changed)
    except:
        failed = True
    assert_true(failed)
    print("PASS real Inkscape exact author recovery; changed fallback paint rejected")


def main() raises:
    contracts()
    benchmark()
    var args = argv()
    if len(args)>1 and args[1] == "--inkscape":
        inkscape_checks()
