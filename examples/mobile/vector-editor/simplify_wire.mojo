"""Keep replacement path controls exact through recovery."""
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned
from moxi_vector.studio import Studio, MAX_PATH_KNOTS
from moxi_vector.bezier import BezierPath, encode_bezier, decode_bezier, bezier_frame_length

# Multiples of eight can be the first byte of an old mark length.
comptime RECORD = UInt8(25)
comptime EXPAND = UInt8(33)
comptime REDRAW = UInt8(34)
comptime TO_PATH = UInt8(36)
comptime DASHES = UInt8(57)
comptime WARP = UInt8(58)
comptime PREPEND = UInt8(73)
comptime APPEND = UInt8(74)
# Same resolved fill record as earlier Knife erasures. Blob also uses it
# when a union can add or remove holes. Older REDRAW records remain valid.
comptime REPLACE_FILL = UInt8(75)
comptime HEADER = 5


def encode(slot: Int, path: BezierPath, operation: UInt8 = RECORD) raises -> List[UInt8]:
    var frame = encode_bezier(path)
    var data = List[UInt8](capacity=HEADER+len(frame))
    data.append(operation)
    _put(data,UInt64(slot),4)
    data.extend(frame^)
    return data^


def to_path(slot: Int) -> List[UInt8]:
    var data = List[UInt8](capacity=HEADER)
    data.append(TO_PATH)
    _put(data,UInt64(slot),4)
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) == HEADER and data[0] == TO_PATH:
        studio.promote_fill(Int(_unsigned(data,1,4)))
        return
    if (len(data) < HEADER+32 or (data[0] != RECORD and data[0] != EXPAND and data[0] != REDRAW
            and data[0] != WARP and data[0] != DASHES and data[0] != PREPEND and data[0] != APPEND
            and data[0] != REPLACE_FILL)
            or bezier_frame_length(data,HEADER) != len(data)-HEADER):
        raise Error("Invalid replacement path frame")
    var path = decode_bezier(data,HEADER,max_knots=MAX_PATH_KNOTS)
    var slot = Int(_unsigned(data,1,4))
    if data[0] == EXPAND:
        studio.expand_stroke(slot,path^)
    elif data[0] == DASHES:
        studio.expand_dashes(slot,path^)
    elif data[0] == WARP:
        studio.warp_path(slot,path^)
    elif data[0] == PREPEND or data[0] == APPEND:
        studio.extend_path(slot,path,data[0] == PREPEND)
    elif data[0] == REPLACE_FILL:
        studio.replace_fill(slot,path^)
    elif data[0] == REDRAW:
        studio.redraw_path(slot,path^)
    else:
        studio.simplify_path(slot,path^)
