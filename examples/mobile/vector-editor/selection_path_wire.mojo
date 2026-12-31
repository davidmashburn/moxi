"""Recover the resolved grid edges, independent of the transient pixel selection."""
from std.math import ceil
from moxi.pixel_channel import LIMIT
from moxi_vector.bezier import BezierKind, BezierPath
from moxi_vector.studio import Studio, MAX_LAYERS, MAX_PATH_KNOTS
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned


comptime RECORD = UInt8(101)
comptime _HEADER = 8
comptime _STRIDE = 6
comptime _END = 1<<23


def _check(path: BezierPath, width: Float32, height: Float32) raises:
    if not path.closed or not path.even_odd or not 4 <= path.count() <= MAX_PATH_KNOTS:
        raise Error("Invalid selection path")
    path.validate_loops()
    var right = min(Float64(LIMIT),ceil(Float64(width)))
    var bottom = min(Float64(LIMIT),ceil(Float64(height)))
    for i in range(path.count()):
        ref p = path._knots[i]
        ref q = path._knots[path.next_index(i)]
        if (not 0.0 <= p.x <= right or not 0.0 <= p.y <= bottom
                or p.x != Float64(Int(p.x)) or p.y != Float64(Int(p.y))
                or p.outgoing != BezierKind.LINE or p.in_x != p.x or p.in_y != p.y
                or p.out_x != p.x or p.out_y != p.y or (p.x == q.x) == (p.y == q.y)):
            raise Error("Invalid selection edge")


def encode(layer: Int, path: BezierPath, color: UInt32,
           width: Float32, height: Float32) raises -> List[UInt8]:
    if not 0 <= layer < MAX_LAYERS or not (color & 255):
        raise Error("Invalid selection path layer or color")
    _check(path,width,height)
    var data = List[UInt8](capacity=_HEADER+_STRIDE*path.count())
    data.append(RECORD)
    data.append(UInt8(layer))
    _put(data,UInt64(color),4)
    _put(data,UInt64(path.count()),2)
    for p in path._knots:
        _put(data,UInt64(Int(p.x)),3)
        _put(data,UInt64(Int(p.y) | (_END if p.loop else 0)),3)
    return data^


def decode(mut studio: Studio, data: List[UInt8], width: Float32, height: Float32) raises:
    if len(data) < _HEADER or data[0] != RECORD:
        raise Error("Invalid selection path header")
    var n = Int(_unsigned(data,6,2))
    if not 4 <= n <= MAX_PATH_KNOTS or len(data) != _HEADER+_STRIDE*n:
        raise Error("Invalid selection path size")
    var path = BezierPath(MAX_PATH_KNOTS)
    var start = 0
    for i in range(n):
        var offset = _HEADER+_STRIDE*i
        var x = Int(_unsigned(data,offset,3))
        var y = Int(_unsigned(data,offset+3,3))
        path.append_line(Float64(x),Float64(y & ~_END))
        if y & _END:
            path.close_loop(start)
            start = i+1
    path.set_closed(True)
    path.even_odd = True
    _check(path,width,height)
    studio.place_trace(Int(data[1]),path^,UInt32(_unsigned(data,2,4)))
