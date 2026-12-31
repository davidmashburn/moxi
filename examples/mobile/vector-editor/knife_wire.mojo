"""Store the small replacement contours, independent of pointer sampling."""
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned
from moxi_vector.studio import Studio
from moxi_vector.knife import MAX_PIECES, MAX_RESULT
from moxi_vector.bezier import BezierPath, encode_bezier, decode_bezier, bezier_frame_length

comptime RECORD = UInt8(63)
comptime HEADER = 6
comptime MAX_BYTES = HEADER+32*MAX_PIECES+56*MAX_RESULT


def encode(slot: Int, pieces: List[BezierPath]) raises -> List[UInt8]:
    if not 2 <= len(pieces) <= MAX_PIECES:
        raise Error("Invalid slice count")
    var data = List[UInt8]()
    data.append(RECORD)
    _put(data,UInt64(slot),4)
    data.append(UInt8(len(pieces)))
    var total = 0
    for index in range(len(pieces)):
        ref piece = pieces[index]
        total += piece.count()
        if total > MAX_RESULT:
            raise Error("Oversized slice")
        data.extend(encode_bezier(piece))
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if (not HEADER < len(data) <= MAX_BYTES or data[0] != RECORD
            or not 2 <= Int(data[5]) <= MAX_PIECES):
        raise Error("Invalid Knife header")
    var pieces = List[BezierPath]()
    var pos = HEADER
    var count = 0
    for _ in range(Int(data[5])):
        var size = bezier_frame_length(data,pos)
        var path = decode_bezier(data,pos,max_knots=MAX_RESULT-count)
        count += path.count()
        pieces.append(path^)
        pos += size
    if pos != len(data):
        raise Error("Extra Knife bytes")
    studio.knife(Int(_unsigned(data,1,4)),pieces^)
