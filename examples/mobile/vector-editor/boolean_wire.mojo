"""Polygon overlay stores the two original slots and ordered operation."""
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned, append_float64 as _put_float, read_float64 as _float
from moxi_vector.boolean import BooleanOp
from moxi_vector.bezier import BezierPath, encode_bezier, decode_bezier, bezier_frame_length
from moxi_vector.boolean import MAX_BOOLEAN_VERTICES
from moxi_vector.faces import Division, MAX_FACES, MAX_SPLIT_KNOTS
from moxi_vector.studio import Studio

comptime RECORD = UInt8(28)
comptime LINEARIZED = UInt8(35)
comptime CURVES = UInt8(68)
comptime DIVISION = UInt8(69)
comptime SIZE = 10


def encode(upper: Int, lower: Int, op: BooleanOp, tolerance: Float64 = 0) -> List[UInt8]:
    var data = List[UInt8](capacity=SIZE+(8 if tolerance != 0 else 0))
    data.append(RECORD if tolerance == 0 else LINEARIZED)
    data.append(UInt8(op.value))
    _put(data,UInt64(upper),4)
    _put(data,UInt64(lower),4)
    if tolerance != 0:
        _put_float(data,tolerance)
    return data^


def resolved(upper: Int, lower: Int, op: BooleanOp, path: BezierPath) raises -> List[UInt8]:
    var data = encode(upper,lower,op)
    data[0] = CURVES
    data.extend(encode_bezier(path))
    return data^


def division(upper: Int, lower: Int, parts: Division) raises -> List[UInt8]:
    parts.validate()
    var data = encode(upper,lower,BooleanOp.DIVIDE)
    data[0] = DIVISION
    data.append(UInt8(len(parts.front)))
    data.append(UInt8(len(parts.back)))
    for side in range(2):
        ref pieces = parts.front if side == 0 else parts.back
        for i in range(len(pieces)):
            data.extend(encode_bezier(pieces[i]))
    return data^


def _divide(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) < SIZE+2 or Int(data[1]) != BooleanOp.DIVIDE.value:
        raise Error("Invalid division header")
    var front = Int(data[SIZE])
    var count = front+Int(data[SIZE+1])
    if not front or not 2 <= count <= MAX_FACES:
        raise Error("Invalid division count")
    var parts = Division()
    var pos = SIZE+2
    var left = MAX_SPLIT_KNOTS
    for i in range(count):
        var size = bezier_frame_length(data,pos)
        var path = decode_bezier(data,pos,max_knots=left)
        left -= path.count()
        if i < front:
            parts.front.append(path^)
        else:
            parts.back.append(path^)
        pos += size
    if pos != len(data):
        raise Error("Invalid division length")
    _ = studio.install_division(Int(_unsigned(data,2,4)),Int(_unsigned(data,6,4)),parts^)


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) and data[0] == DIVISION:
        _divide(studio,data)
        return
    if len(data) and data[0] == CURVES:
        if len(data) < SIZE+32 or bezier_frame_length(data,SIZE) != len(data)-SIZE:
            raise Error("Invalid resolved Mix length")
        var path = decode_bezier(data,SIZE,max_knots=2*MAX_BOOLEAN_VERTICES)
        _ = studio.install_mix(Int(_unsigned(data,2,4)),Int(_unsigned(data,6,4)),BooleanOp(Int(data[1])),path^)
        return
    var linear = len(data) == SIZE+8 and data[0] == LINEARIZED
    if (not linear and (len(data) != SIZE or data[0] != RECORD)) or Int(data[1]) > BooleanOp.DIVIDE.value:
        raise Error("Invalid polygon operation")
    var tolerance = _float(data,SIZE) if linear else Float64(0)
    if linear and not 1e-7 <= tolerance <= 1e4:
        raise Error("Invalid Mix precision")
    _ = studio.boolean_paths(Int(_unsigned(data,2,4)),Int(_unsigned(data,6,4)),BooleanOp(Int(data[1])),tolerance)
