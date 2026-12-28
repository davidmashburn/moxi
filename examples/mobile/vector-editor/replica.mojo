"""Independent copies. One bounded record stores exact, transformed author geometry."""
import base
from moxi_vector.archive import _put, _unsigned, encode_mark, decode_mark
from moxi_vector.bezier import BezierPath, BezierKnot
from moxi_vector.fill import fill_valid
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, MAX_PATH_KNOTS

comptime GROUP_RECORD = UInt8(15)
comptime COPY_MARKS = 4096
comptime COPY_POINTS = 65536
comptime COPY_BYTES = 2*1024*1024
comptime HEADER = 6


@fieldwise_init
struct Repeat(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime DUPLICATE = Self(0)
    comptime MIRROR_X = Self(1)
    comptime MIRROR_Y = Self(2)


@fieldwise_init
struct Mapping(ImplicitlyCopyable):
    var sx: Float64
    var sy: Float64
    var dx: Float64
    var dy: Float64

    def x(self, value: Float64) -> Float64:
        return self.sx*value + self.dx

    def y(self, value: Float64) -> Float64:
        return self.sy*value + self.dy


def validate(mark: Mark) raises:
    for p in mark.points:
        if not (abs(p.x) <= 1e12 and abs(p.y) <= 1e12 and p.width >= 0 and p.width <= 1e6):
            raise Error("Invalid copy coordinates")
    if mark.filled and not fill_valid(mark.points):
        raise Error("Collapsed copy")


def stage_copies(source: Studio, slots: List[Int], kind: Repeat, width: Float64,
                 height: Float64, step: Float64) raises -> Studio:
    if not 0 < len(slots) <= COPY_MARKS:
        raise Error("Copy fewer objects")
    var batch = Studio()
    var previous = -1
    var total = 0
    for slot in slots:
        if slot <= previous or not source.can_touch(slot):
            raise Error("Invalid copy selection")
        previous = slot
        ref original = source.marks[slot]
        var d = source.offset(slot)
        var t = Mapping(1, 1, d.x, d.y)
        if kind == Repeat.MIRROR_X:
            t.sx = -1
            t.dx = width-d.x
        elif kind == Repeat.MIRROR_Y:
            t.sy = -1
            t.dy = height-d.y
        elif kind == Repeat.DUPLICATE:
            t.dx += step
            t.dy += step
        else:
            raise Error("Unknown repeat operation")
        if original.curve >= 0:
            ref path = source.curves[Int(original.curve)]
            var transformed = BezierPath(MAX_PATH_KNOTS)
            for k in path._knots:
                transformed.append_knot(BezierKnot(t.x(k.x), t.y(k.y), t.x(k.in_x),
                    t.y(k.in_y), t.x(k.out_x), t.y(k.out_y), k.outgoing))
            transformed.set_closed(path.closed)
            batch.append_curve(transformed^, original.color, source.curve_info[Int(original.curve)].width,
                               0, record=False, filled=original.filled)
            total += path.count()
        else:
            total += len(original.points)
            if total > COPY_POINTS:
                raise Error("Copy fewer points")
            var vertices = List[InkVertex](capacity=len(original.points))
            for p in original.points:
                vertices.append(InkVertex(t.x(p.x), t.y(p.y), p.width))
            var mark = Mark(vertices^, original.color, 0, original.filled)
            validate(mark)
            batch.append_mark(mark^)
        if total+batch.curve_samples_used > COPY_POINTS:
            raise Error("Copy less geometry")
    return batch^


def encode(batch: Studio, layer: Int) raises -> List[UInt8]:
    var data = List[UInt8]()
    data.append(GROUP_RECORD)
    data.append(UInt8(layer))
    _put(data, UInt64(len(batch.marks)), 4)
    for i in range(len(batch.marks)):
        var frame: List[UInt8]
        if batch.marks[i].curve >= 0:
            frame = base.pen_record(batch, i)
        else:
            frame = encode_mark(batch.marks[i])
        if len(data)+len(frame)+4 > COPY_BYTES:
            raise Error("Copy exceeds history record limit")
        _put(data, UInt64(len(frame)), 4)
        data.extend(frame^)
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if not HEADER < len(data) <= COPY_BYTES or data[0] != GROUP_RECORD:
        raise Error("Incomplete group header")
    var layer = Int(data[1])
    var n = Int(_unsigned(data, 2, 4))
    if not 0 < n <= COPY_MARKS or not studio.editable(layer):
        raise Error("Invalid copy destination")
    var batch = Studio()
    var pos = HEADER
    var total = 0
    for _ in range(n):
        if pos+4 > len(data):
            raise Error("Missing copy length")
        var size = Int(_unsigned(data, pos, 4))
        pos += 4
        if not 0 < size <= len(data)-pos:
            raise Error("Invalid copy length")
        var frame = List[UInt8](capacity=size)
        for j in range(pos, pos+size):
            frame.append(data[j])
        pos += size
        if size%8 == 3 and frame[0] == base.PEN:
            base.read_pen(batch, frame, True)
            total += batch.curves[len(batch.curves)-1].count()
        else:
            var mark = decode_mark(frame)
            total += len(mark.points)
            validate(mark)
            batch.append_mark(mark^)
        if total+batch.curve_samples_used > COPY_POINTS:
            raise Error("Copy exceeds point budget")
    if pos != len(data):
        raise Error("Trailing data in group")
    studio.append_group(batch^, layer)
