"""Lossless recovery frames for single freehand strokes and filled outlines.

The layer byte and flags precede little-endian color and count (u32 each).
Each vertex carries x, y and width in that order. A flat nib writes width
only on the first vertex. Full-precision columns retain their Float64 bits.
"""
from std.memory import bitcast
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from moxi_vector.ink import InkVertex
from moxi_vector.fill import fill_valid
from moxi_vector.studio import Mark, MAX_LAYERS
from moxi_vector.drawing_svg import DRAWING_SVG_MAX_MARK_POINTS

comptime MAX_RECORD_BYTES = 16*1024*1024
# Legacy pressure frames start with their length, a multiple of eight.
comptime RECORD = UInt8(81)
comptime HEADER = 11
comptime FILLED = UInt8(1)
comptime X32 = UInt8(2)
comptime Y32 = UInt8(4)
comptime WIDTH32 = UInt8(8)
comptime FLAT = UInt8(16)
comptime OPTIONS = X32 | Y32 | WIDTH32 | FLAT


def _bits(value: Float64) -> UInt64:
    return bitcast[DType.uint64](value)


def _exact(value: Float64) -> Bool:
    # Never rely on subnormal float32 conversions across hosts that
    # flush them to zero. Keep signed zeros and tiny doubles bit-exact.
    var bits = _bits(value) & 0x7fffffffffffffff
    return bits == 0 or (bits >= 0x3810000000000000 and _bits(Float64(Float32(value))) == _bits(value))


def _valid(p: InkVertex) -> Bool:
    return abs(p.x) <= 1e12 and abs(p.y) <= 1e12 and Float64(0) <= p.width <= 1e6


def _count(n: Int, filled: Bool, limit: Int) -> Bool:
    return (3 if filled else 1) <= n <= limit


def measure(points: List[InkVertex], filled: Bool) raises -> UInt8:
    """Choose one layout for the whole stroke without making a copy."""
    return _measure(points,filled,DRAWING_SVG_MAX_MARK_POINTS,standalone=True)


def _measure(points: List[InkVertex], filled: Bool, limit: Int, standalone: Bool) raises -> UInt8:
    # Imported archives predate the live input cap and the fill area test.
    if not _count(len(points),filled,limit) or (standalone and filled and not fill_valid(points)):
        raise Error("Invalid freehand outline")
    var flags = OPTIONS
    var width = _bits(points[0].width)
    for p in points:
        if not _valid(p):
            raise Error("Invalid freehand vertex")
        if not _exact(p.x):
            flags &= ~X32
        if not _exact(p.y):
            flags &= ~Y32
        if not _exact(p.width):
            flags &= ~WIDTH32
        if _bits(p.width) != width:
            flags &= ~FLAT
    return flags | UInt8(filled)


def size(n: Int, flags: UInt8) -> Int:
    var xy = (4 if flags & X32 else 8)+(4 if flags & Y32 else 8)
    var w = 4 if flags & WIDTH32 else 8
    return HEADER+n*xy+(w if flags & FLAT else n*w)


def _put_number(mut data: List[UInt8], value: Float64, narrow: UInt8):
    if narrow:
        _put(data,UInt64(bitcast[DType.uint32](Float32(value))),4)
    else:
        _put_float(data,value)


def _append(mut data: List[UInt8], points: List[InkVertex], layer: Int, color: UInt32, flags: UInt8):
    """Internal writer for the unchanged points just inspected by measure."""
    data.append(RECORD)
    data.append(UInt8(layer))
    data.append(flags)
    _put(data,UInt64(color),4)
    _put(data,UInt64(len(points)),4)
    for i in range(len(points)):
        ref p = points[i]
        _put_number(data,p.x,flags & X32)
        _put_number(data,p.y,flags & Y32)
        if not i or not (flags & FLAT):
            _put_number(data,p.width,flags & WIDTH32)


def _number(data: List[UInt8], mut pos: Int, narrow: UInt8) raises -> Float64:
    if narrow:
        var bits = UInt32(_unsigned(data,pos,4))
        pos += 4
        if UInt32(0) < (bits & 0x7fffffff) < 0x00800000:
            raise Error("Nonportable small float in freehand record")
        return Float64(bitcast[DType.float32](bits))
    var value = _float(data,pos)
    pos += 8
    return value


def decode(data: List[UInt8]) raises -> Mark:
    var pos = 0
    return _read(data,pos,DRAWING_SVG_MAX_MARK_POINTS,standalone=True)


def _read(data: List[UInt8], mut pos: Int, limit: Int, standalone: Bool) raises -> Mark:
    var start = pos
    if (start < 0 or len(data)-start < HEADER or data[start] != RECORD
            or Int(data[start+1]) >= MAX_LAYERS):
        raise Error("Invalid freehand header")
    var flags = data[start+2]
    var filled = Bool(flags & FILLED)
    var n = Int(_unsigned(data,start+7,4))
    if flags & ~(OPTIONS | FILLED) or not _count(n,filled,limit):
        raise Error("Invalid freehand layout")
    var bytes = size(n,flags)
    if bytes > len(data)-start or (standalone and bytes != len(data)-start):
        raise Error("Invalid freehand size")
    var points = List[InkVertex](capacity=n)
    pos += HEADER
    var width = Float64(0)
    for i in range(n):
        var x = _number(data,pos,flags & X32)
        var y = _number(data,pos,flags & Y32)
        if not i or not (flags & FLAT):
            width = _number(data,pos,flags & WIDTH32)
        var p = InkVertex(x,y,width)
        if not _valid(p):
            raise Error("Invalid freehand vertex")
        points.append(p)
    if standalone and filled and not fill_valid(points):
        raise Error("Invalid freehand area")
    return Mark(points^,UInt32(_unsigned(data,start+3,4)),Int(data[start+1]),filled)
