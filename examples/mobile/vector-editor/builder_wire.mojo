"""Persist the accepted outline independently of selection and zoom."""
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned
from moxi_vector.bezier import BezierPath, encode_bezier, decode_bezier, bezier_frame_length
from moxi_vector.boolean import MAX_BOOLEAN_VERTICES
from moxi_vector.studio import Studio

comptime RECORD = UInt8(42)
comptime CURVES = UInt8(70)
comptime HEADER = 10


def encode(upper: Int, lower: Int, path: BezierPath, duplicate: Bool, curves: Bool = False) raises -> List[UInt8]:
    var payload = encode_bezier(path)
    var result = List[UInt8](capacity=HEADER+len(payload))
    result.append(CURVES if curves else RECORD)
    result.append(UInt8(duplicate))
    _put(result,UInt64(upper),4)
    _put(result,UInt64(lower),4)
    result.extend(payload^)
    return result^


def decode(mut book: Studio, data: List[UInt8]) raises:
    if (len(data) < HEADER+32 or (data[0] != RECORD and data[0] != CURVES) or data[1] > 1
            or bezier_frame_length(data,HEADER) != len(data)-HEADER):
        raise Error("Invalid region record")
    var path = decode_bezier(data,HEADER,max_knots=MAX_BOOLEAN_VERTICES)
    _ = book.build_shape(Int(_unsigned(data,2,4)),Int(_unsigned(data,6,4)),path^,data[1] == 1,data[0] == CURVES)
