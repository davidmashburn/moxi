"""Replay simple miters by distance and preserve accepted curves verbatim."""
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned
from moxi_vector.bezier import BezierPath, encode_bezier, decode_bezier, bezier_frame_length
from moxi_vector.parallel import MAX_PARALLEL
from moxi_vector.studio import Studio

comptime RECORD = UInt8(29)
comptime CURVES = UInt8(71)
comptime HEADER = 6
comptime SIZE = 8


def encode(slot: Int, distance: Int, duplicate: Bool) -> List[UInt8]:
    var data = List[UInt8](capacity=SIZE)
    data.append(RECORD)
    _put(data,UInt64(slot),4)
    data.append(UInt8(abs(distance)))
    data.append(UInt8(distance < 0))
    data.append(UInt8(duplicate))
    return data^


def resolved(slot: Int, path: BezierPath, duplicate: Bool) raises -> List[UInt8]:
    var data = List[UInt8]()
    data.append(CURVES)
    _put(data,UInt64(slot),4)
    data.append(UInt8(duplicate))
    data.extend(encode_bezier(path))
    return data^


def decode(mut book: Studio, data: List[UInt8]) raises:
    if len(data) >= HEADER and data[0] == CURVES:
        if data[5] > 1 or HEADER+bezier_frame_length(data,HEADER) != len(data):
            raise Error("Invalid offset geometry record")
        var path = decode_bezier(data,HEADER,max_knots=MAX_PARALLEL)
        book.install_offset(Int(_unsigned(data,1,4)),path^,Bool(data[5]))
        return
    if len(data) != SIZE or data[0] != RECORD or data[6] > 1 or data[7] > 1:
        raise Error("Invalid offset record")
    var distance = Int(data[5])
    book.offset_path(Int(_unsigned(data,1,4)),-distance if data[6] else distance,Bool(data[7]))
