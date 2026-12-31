"""Portable exact-bit codec replay and bounded malformed-input experiments."""
from std.collections import List
from std.math import sin
from std.memory import bitcast
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex, InkSample
from moxi_vector.studio import Mark, Studio, plain_svg
from moxi_vector.archive import append_mark_frame, decode_mark_at, validate_mark_frame
from moxi_vector.archive import ArchiveLimits, InkArchive, encode_archive, decode_archive, encode_mark, decode_mark, validate_archive


def same_float(a: Float64, b: Float64) raises:
    assert_equal(bitcast[DType.uint64](a), bitcast[DType.uint64](b))


def same_mark(a: Mark, b: Mark) raises:
    assert_equal(a.color, b.color)
    assert_equal(len(a.points), len(b.points))
    for i in range(len(a.points)):
        same_float(a.points[i].x, b.points[i].x)
        same_float(a.points[i].y, b.points[i].y)
        same_float(a.points[i].width, b.points[i].width)


def fixture(mark_count: Int, points_per_mark: Int, variable_width: Bool = True) -> Studio:
    var studio = Studio()
    studio.marks.reserve(mark_count)
    for mark in range(mark_count):
        var points = List[InkVertex](capacity=points_per_mark)
        for i in range(points_per_mark):
            var width: Float64 = 6
            if variable_width:
                width += 3*sin(Float64(i)*0.17)
            points.append(InkVertex(Float64(mark%40)*20+Float64(i),
                                    Float64(mark//40)*20+sin(Float64(i)*0.11)*10, width))
        studio.append_mark(Mark(points^, UInt32(0x20406080)+UInt32(mark)))
    return studio^


def rejected(data: List[UInt8], limits: ArchiveLimits = ArchiveLimits()) raises:
    var caught = False
    try:
        _ = decode_archive(data, limits)
    except:
        caught = True
    assert_true(caught)


def rejected_mark(data: List[UInt8]) raises:
    var caught = False
    try:
        _ = decode_mark(data)
    except:
        caught = True
    assert_true(caught)


def put(mut data: List[UInt8], offset: Int, value: UInt64, count: Int):
    for i in range(count):
        data[offset+i] = UInt8((value >> UInt64(i*8)) & 255)


def check_rejections() raises:
    var studio = fixture(2, 2)
    var valid = encode_archive(studio, 640, 480)
    # Every truncation boundary, not just the final missing byte.
    var truncated = List[UInt8]()
    for i in range(len(valid)):
        rejected(truncated)
        truncated.append(valid[i])
    var damaged = valid.copy()
    damaged[0] = 0
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 8, 2, 2)
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 10, 1, 2)
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 12, 0xffffffff, 4)
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 32, 0xffffffff, 4)
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 36, 2, 2)
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 38, 1, 2)
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 32, 15, 4)
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 44, 1, 4)
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 44, 0xffffffff, 4)
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 44, 0, 4)
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 48, 0x7ff0000000000000, 8)  # Infinite x.
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 64, 0xbff0000000000000, 8)  # Negative width.
    rejected(damaged)
    damaged = valid.copy()
    put(damaged, 16, 0x7ff8000000000001, 8)  # NaN page.
    rejected(damaged)
    damaged = valid.copy()
    damaged.append(0)
    rejected(damaged)
    rejected(valid, ArchiveLimits(max_bytes=len(valid)-1))
    rejected(valid, ArchiveLimits(max_marks=1))
    rejected(valid, ArchiveLimits(max_points_per_mark=1))
    rejected(valid, ArchiveLimits(max_total_points=3))
    # Late malformed data fails the preflight before any decoded lists exist.
    damaged = valid.copy()
    put(damaged, len(damaged)-8, 0x7ff8000000000001, 8)
    rejected(damaged)
    var after = encode_archive(studio, 640, 480)
    assert_equal(len(valid), len(after))
    for i in range(len(valid)):
        assert_equal(valid[i], after[i])
    print("PASS every truncation, malformed version/frame/count/flags, limits, nonfinite, negative width, trailing data, source unchanged")


def check_exact_bits() raises:
    var studio = fixture(1, 3)
    studio.marks[0].points[0] = InkVertex(bitcast[DType.float64](UInt64(0x8000000000000000)),
                                        bitcast[DType.float64](UInt64(1)), 0)
    studio.marks[0].points[1] = InkVertex(bitcast[DType.float64](UInt64(0x7fefffffffffffff)),
                                        -1.2345678901234567, 0.125)
    studio.marks[0].points[2].width = bitcast[DType.float64](UInt64(0x8000000000000000))
    var bytes = encode_archive(studio, 123.45678901234567, 987.6543210987654)
    var restored = decode_archive(bytes)
    same_mark(studio.marks[0], restored.marks[0])
    same_float(restored.page_width, 123.45678901234567)
    same_float(restored.page_height, 987.6543210987654)
    var frame = encode_mark(studio.marks[0])
    var mark = decode_mark(frame)
    same_mark(studio.marks[0], mark)
    var record = List[UInt8]()
    record.append(17)
    append_mark_frame(record, mark)
    record.append(42)
    assert_equal(validate_mark_frame(record, 1), 3)
    var embedded = decode_mark_at(record, 1)
    same_mark(mark, embedded)
    for offset in [-1, len(record)-1, len(record)+1]:
        var rejected_offset = False
        try:
            _ = decode_mark_at(record, offset)
        except:
            rejected_offset = True
        assert_true(rejected_offset)
    var original = record.copy()
    var refused = False
    try:
        append_mark_frame(record, mark, ArchiveLimits(max_points_per_mark=2))
    except:
        refused = True
    assert_true(refused)
    assert_equal(len(record), len(original))
    for i in range(len(record)):
        assert_equal(record[i], original[i])
    assert_equal(len(frame), 16+3*24)
    assert_equal(bytes[0], UInt8(77))
    assert_equal(bytes[1], UInt8(79))
    assert_equal(bytes[8], UInt8(1))
    assert_equal(bytes[9], UInt8(0))
    assert_equal(frame[8], UInt8(studio.marks[0].color & 255))
    # Independent little-endian scalar fixtures: -0 and the smallest subnormal.
    assert_equal(frame[16], UInt8(0))
    assert_equal(frame[23], UInt8(128))
    assert_equal(frame[24], UInt8(1))
    assert_equal(frame[31], UInt8(0))
    var truncated = List[UInt8]()
    for i in range(len(frame)):
        rejected_mark(truncated)
        truncated.append(frame[i])
    truncated.append(0)
    rejected_mark(truncated)
    var invalid_frame = frame.copy()
    put(invalid_frame, 12, 0xffffffff, 4)
    rejected_mark(invalid_frame)
    invalid_frame = frame.copy()
    put(invalid_frame, 16, 0x7ff8000000000001, 8)
    rejected_mark(invalid_frame)
    var empty = Studio()
    var empty_bytes = encode_archive(empty, 64, 64)
    assert_equal(len(empty_bytes), 32)
    var empty_restored = decode_archive(empty_bytes)
    assert_equal(len(empty_restored.marks), 0)
    # Active/predicted and undone content is excluded, as with SVG.
    assert_true(empty.start(InkSample(0, 20, 20)))
    empty.commit()
    empty.undo()
    assert_true(empty.start(InkSample(0, 30, 30)))
    var only_committed = encode_archive(empty, 64, 64)
    assert_equal(len(only_committed), 32)
    var invalid = fixture(1, 1)
    invalid.marks[0].points[0].width = bitcast[DType.float64](UInt64(0x7ff0000000000000))
    var caught = False
    try:
        _ = encode_archive(invalid, 64, 64)
    except:
        caught = True
    assert_true(caught)
    caught = False
    try:
        _ = encode_archive(studio, 0, 64)
    except:
        caught = True
    assert_true(caught)
    var empty_mark = fixture(1, 0)
    caught = False
    try:
        _ = encode_archive(empty_mark, 64, 64)
    except:
        caught = True
    assert_true(caught)
    print("PASS exact Float64 bits, signed zero, subnormal, finite extremes, RGBA, page size, independent mark, empty page, committed-only encoding")


def benchmark(variable_width: Bool) raises:
    var studio = fixture(1000, 32, variable_width)
    for repeat in range(3):
        var started = perf_counter_ns()
        var bytes = encode_archive(studio, 1024, 768)
        var encode_ns = perf_counter_ns()-started
        started = perf_counter_ns()
        var restored = decode_archive(bytes)
        var decode_ns = perf_counter_ns()-started
        started = perf_counter_ns()
        var svg = plain_svg(studio, 1024, 768)
        var svg_ns = perf_counter_ns()-started
        assert_equal(len(restored.marks), 1000)
        for i in range(len(studio.marks)):
            same_mark(studio.marks[i], restored.marks[i])
        var info = validate_archive(bytes)
        assert_equal(info.total_points, 32000)
        assert_equal(len(bytes), 32+1000*(16+32*24))
        print("1000_strokes variable_width=", variable_width, " repeat=", repeat,
              " binary_bytes=", len(bytes), " svg_bytes=", len(svg.as_bytes()),
              " encode_ms=", Float64(encode_ns)/1e6, " decode_ms=", Float64(decode_ns)/1e6,
              " svg_ms=", Float64(svg_ns)/1e6)


def main() raises:
    check_exact_bits()
    check_rejections()
    benchmark(False)
    benchmark(True)
