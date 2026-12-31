"""Version 1 portable, lossless editable mark bytes; no I/O or journal policy.

All integers and IEEE-754 Float64 bit patterns are little endian.
Page header (32 bytes): magic u64, version u16, reserved=0 u16,
mark_count u32, page_width f64, page_height f64.
Independent mark frame (16+24*N bytes): inclusive byte_length u32,
version u16, kind u16, RGBA color u32, point_count u32, then N
triples of x/y/width f64. Empty marks are invalid; an empty page is valid.

The original stroke frame is (version 1, kind 0). Closed nonzero fills
use (version 2, kind 1) and at least three vertices, so older decoders
reject them instead of displaying open strokes. The page envelope stays v1.

The outer journal owns checksums, transaction ordering, append/pop operations
and durability. A journal append carries encode_mark's independent frame;
undo needs only the journal's pop operation. Snapshot mark_count describes
that snapshot, not subsequent journal entries. Only committed Studio.marks
are saved, matching plain_svg's active/undone exclusion.

Decoders preflight the whole input, including every finite scalar and all
limits, before allocating any output lists. They return a new owner and
never mutate an existing document. Limits apply to already supplied bytes;
the caller must also bound its filesystem read. Exact finite bit patterns,
including signed zero/subnormals, are preserved. This format stores Studio's
editable width vertices, not original stylus pressure/time/ID samples.
"""
from std.collections import List
from std.math import isfinite
from .wire import read_unsigned as _unsigned, read_float64 as _float, append_unsigned as _put, append_float64 as _put_float
from .ink import InkVertex
from .studio import Mark, Studio, LayerStyle

comptime ARCHIVE_VERSION = 1
comptime FILL_VERSION = 2
comptime FILL_KIND = 1
comptime ARCHIVE_HEADER_BYTES = 32
comptime MARK_HEADER_BYTES = 16
comptime VERTEX_BYTES = 24
comptime _MAGIC: UInt64 = 0x004b4e4949584f4d


struct ArchiveLimits(ImplicitlyCopyable):
    var max_bytes: Int
    var max_marks: Int
    var max_points_per_mark: Int
    var max_total_points: Int

    def __init__(out self, max_bytes: Int = 64*1024*1024,
                 max_marks: Int = 1000000, max_points_per_mark: Int = 1000000,
                 max_total_points: Int = 2000000):
        self.max_bytes = max_bytes
        self.max_marks = max_marks
        self.max_points_per_mark = max_points_per_mark
        self.max_total_points = max_total_points

    def valid(self) -> Bool:
        return (self.max_bytes >= ARCHIVE_HEADER_BYTES and self.max_bytes <= 1073741824
                and self.max_marks >= 0 and self.max_marks <= 16777216
                and self.max_points_per_mark >= 1 and self.max_points_per_mark <= 16777216
                and self.max_total_points >= 1 and self.max_total_points <= 33554432)


@fieldwise_init
struct ArchiveHeader(ImplicitlyCopyable):
    var page_width: Float64
    var page_height: Float64
    var mark_count: Int
    var total_points: Int


struct InkArchive(Movable):
    var page_width: Float64
    var page_height: Float64
    var marks: List[Mark]

    def __init__(out self, width: Float64, height: Float64):
        self.page_width = width
        self.page_height = height
        self.marks = List[Mark]()


def _page_valid(width: Float64, height: Float64) -> Bool:
    return isfinite(width) and isfinite(height) and width > 0 and height > 0


def _vertex_valid(point: InkVertex) -> Bool:
    return isfinite(point.x) and isfinite(point.y) and isfinite(point.width) and point.width >= 0


def mark_frame_bytes(mark: Mark, limits: ArchiveLimits = ArchiveLimits()) raises -> Int:
    """Validate a source mark before reserving space for an embedded frame."""
    if not limits.valid():
        raise Error("Invalid archive limits")
    if mark.curve >= 0:
        raise Error("A Pen path requires a curve record")
    var count = len(mark.points)
    if count < (3 if mark.filled else 1) or count > limits.max_points_per_mark or count > limits.max_total_points:
        raise Error("Archive mark point limit")
    var size = MARK_HEADER_BYTES+count*VERTEX_BYTES
    if size > limits.max_bytes:
        raise Error("Archive mark byte limit")
    for point in mark.points:
        if not _vertex_valid(point):
            raise Error("Archive nonfinite coordinate or invalid width")
    return size


def _append_mark(mut data: List[UInt8], mark: Mark, dx: Float64 = 0, dy: Float64 = 0):
    _put(data, UInt64(MARK_HEADER_BYTES+len(mark.points)*VERTEX_BYTES), 4)
    _put(data, UInt64(FILL_VERSION if mark.filled else ARCHIVE_VERSION), 2)
    _put(data, UInt64(FILL_KIND if mark.filled else 0), 2)
    _put(data, UInt64(mark.color), 4)
    _put(data, UInt64(len(mark.points)), 4)
    for point in mark.points:
        _put_float(data, point.x if dx == 0 else point.x+dx)
        _put_float(data, point.y if dy == 0 else point.y+dy)
        _put_float(data, point.width)


def append_mark_frame(mut data: List[UInt8], mark: Mark, limits: ArchiveLimits = ArchiveLimits()) raises:
    """Append one checked mark without copying the surrounding record."""
    _ = mark_frame_bytes(mark, limits)
    _append_mark(data, mark)


def encode_mark(mark: Mark, limits: ArchiveLimits = ArchiveLimits()) raises -> List[UInt8]:
    """One independent frame, suitable as an outer journal's append payload."""
    if not limits.valid():
        raise Error("Invalid archive limits")
    var size = mark_frame_bytes(mark, limits)
    var result = List[UInt8](capacity=size)
    _append_mark(result, mark)
    return result^


def encode_archive(studio: Studio, page_width: Float64, page_height: Float64,
                   limits: ArchiveLimits = ArchiveLimits()) raises -> List[UInt8]:
    if not limits.valid() or not _page_valid(page_width, page_height):
        raise Error("Invalid archive limits or page dimensions")
    if len(studio.layers) != 1 or studio.layers[0].style != LayerStyle(True, False, 100):
        raise Error("Archive v1 cannot represent layer settings")
    if studio.visible_count() > limits.max_marks:
        raise Error("Archive mark count limit")
    var size = ARCHIVE_HEADER_BYTES
    var total_points = 0
    for i in range(len(studio.marks)):
        if studio.marks[i].hidden:
            continue
        var mark_size = mark_frame_bytes(studio.marks[i], limits)
        if mark_size > limits.max_bytes-size:
            raise Error("Archive byte limit")
        size += mark_size
        total_points += len(studio.marks[i].points)
        if total_points > limits.max_total_points:
            raise Error("Archive total point limit")
    var result = List[UInt8](capacity=size)
    _put(result, _MAGIC, 8)
    _put(result, UInt64(ARCHIVE_VERSION), 2)
    _put(result, 0, 2)
    _put(result, UInt64(studio.visible_count()), 4)
    _put_float(result, page_width)
    _put_float(result, page_height)
    for i in range(len(studio.marks)):
        if not studio.marks[i].hidden:
            var delta = studio.offset(i)
            _append_mark(result, studio.marks[i], delta.x, delta.y)
    return result^


def validate_mark_frame(data: List[UInt8], offset: Int, limits: ArchiveLimits = ArchiveLimits()) raises -> Int:
    """Preflight an embedded frame and return its vertex count. Trailing records are allowed."""
    if not limits.valid():
        raise Error("Invalid archive limits")
    if offset < 0 or offset > len(data) or len(data)-offset < MARK_HEADER_BYTES:
        raise Error("Truncated archive mark header")
    var size = Int(_unsigned(data, offset, 4))
    var version = _unsigned(data, offset+4, 2)
    var kind = _unsigned(data, offset+6, 2)
    var filled = version == FILL_VERSION and kind == FILL_KIND
    if (size < MARK_HEADER_BYTES or size > limits.max_bytes or size > len(data)-offset
            or not (filled or (version == ARCHIVE_VERSION and kind == 0))):
        raise Error("Invalid archive mark frame")
    var count = Int(_unsigned(data, offset+12, 4))
    if (count < (3 if filled else 1) or count > limits.max_points_per_mark or count > limits.max_total_points
            or count > (size-MARK_HEADER_BYTES)//VERTEX_BYTES
            or size != MARK_HEADER_BYTES+count*VERTEX_BYTES):
        raise Error("Invalid archive mark point count")
    var cursor = offset+MARK_HEADER_BYTES
    for _ in range(count):
        var point = InkVertex(_float(data, cursor), _float(data, cursor+8), _float(data, cursor+16))
        if not _vertex_valid(point):
            raise Error("Archive nonfinite coordinate or invalid width")
        cursor += VERTEX_BYTES
    return count


def validate_archive(data: List[UInt8], limits: ArchiveLimits = ArchiveLimits()) raises -> ArchiveHeader:
    """Allocation-free output preflight; rejects trailing data as well."""
    if not limits.valid() or len(data) < ARCHIVE_HEADER_BYTES or len(data) > limits.max_bytes:
        raise Error("Archive byte limit or truncated page header")
    if (_unsigned(data, 0, 8) != _MAGIC or _unsigned(data, 8, 2) != ARCHIVE_VERSION
            or _unsigned(data, 10, 2) != 0):
        raise Error("Unsupported archive header")
    var count = Int(_unsigned(data, 12, 4))
    var width = _float(data, 16)
    var height = _float(data, 24)
    if not _page_valid(width, height):
        raise Error("Invalid archive page dimensions")
    if count > limits.max_marks or count > (len(data)-ARCHIVE_HEADER_BYTES)//(MARK_HEADER_BYTES+VERTEX_BYTES):
        raise Error("Archive mark count limit")
    var cursor = ARCHIVE_HEADER_BYTES
    var total = 0
    for _ in range(count):
        total += validate_mark_frame(data, cursor, limits)
        if total > limits.max_total_points:
            raise Error("Archive total point limit")
        cursor += Int(_unsigned(data, cursor, 4))
    if cursor != len(data):
        raise Error("Archive trailing bytes")
    return ArchiveHeader(width, height, count, total)


def _decode_frame(data: List[UInt8], offset: Int) -> Mark:
    # Entire input was preflighted before reaching any output allocation.
    var color = UInt32(_unsigned(data, offset+8, 4))
    var count = Int(_unsigned(data, offset+12, 4))
    var points = List[InkVertex](capacity=count)
    var cursor = offset+MARK_HEADER_BYTES
    for _ in range(count):
        points.append(InkVertex(_float(data, cursor), _float(data, cursor+8), _float(data, cursor+16)))
        cursor += VERTEX_BYTES
    return Mark(points^, color, filled=_unsigned(data, offset+6, 2) == FILL_KIND)


def decode_mark_at(data: List[UInt8], offset: Int, limits: ArchiveLimits = ArchiveLimits()) raises -> Mark:
    """Decode one embedded mark. The surrounding format owns trailing bytes."""
    _ = validate_mark_frame(data, offset, limits)
    return _decode_frame(data, offset)


def decode_mark(data: List[UInt8], limits: ArchiveLimits = ArchiveLimits()) raises -> Mark:
    if not limits.valid() or len(data) > limits.max_bytes:
        raise Error("Invalid archive limits or mark byte limit")
    _ = validate_mark_frame(data, 0, limits)
    if Int(_unsigned(data, 0, 4)) != len(data):
        raise Error("Archive trailing mark bytes")
    return _decode_frame(data, 0)


def decode_archive(data: List[UInt8], limits: ArchiveLimits = ArchiveLimits()) raises -> InkArchive:
    var header = validate_archive(data, limits)
    var result = InkArchive(header.page_width, header.page_height)
    result.marks.reserve(header.mark_count)
    var cursor = ARCHIVE_HEADER_BYTES
    for _ in range(header.mark_count):
        result.marks.append(_decode_frame(data, cursor))
        cursor += Int(_unsigned(data, cursor, 4))
    return result^
