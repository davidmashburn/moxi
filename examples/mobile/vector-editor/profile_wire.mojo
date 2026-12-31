"""One self-contained local profile. No coordinates or drawing references."""
from moxi.host_preferences import LIMIT, preference_checksum
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned
from moxi_vector.widths import WidthStamp
from moxi_vector.profile_fit import MAX_KNOTS, UNIT, code, compact

comptime VERSION = UInt8(1)
comptime HEADER = 2
comptime PAIR = 4
comptime TRAILER = 4


def encode(source: WidthStamp) raises -> List[UInt8]:
    comptime assert HEADER+MAX_KNOTS*PAIR+TRAILER <= LIMIT
    var fitted = compact(source)
    var n = len(fitted.positions)
    var data = List[UInt8](capacity=HEADER+n*PAIR+TRAILER)
    data.append(VERSION)
    data.append(UInt8(n))
    for i in range(n):
        _put(data,UInt64(code(fitted.positions[i])),2)
        _put(data,UInt64(code(fitted.levels[i])),2)
    _put(data,UInt64(preference_checksum(data,len(data))),TRAILER)
    return data^


def decode(data: List[UInt8]) raises -> WidthStamp:
    if len(data) < HEADER or data[0] != VERSION:
        raise Error("Unknown width profile")
    var n = Int(data[1])
    var end = HEADER+n*PAIR
    if (not 2 <= n <= MAX_KNOTS or len(data) != end+TRAILER
            or UInt64(preference_checksum(data,end)) != _unsigned(data,end,TRAILER)):
        raise Error("Damaged width profile")
    var profile = WidthStamp()
    var last = -1
    var peak = False
    for i in range(n):
        var offset = HEADER+i*PAIR
        var t = Int(_unsigned(data,offset,2))
        var level = Int(_unsigned(data,offset+2,2))
        if (i == 0 and t != 0) or t <= last or not level:
            raise Error("Invalid width knot")
        last = t
        peak = peak or level == UNIT
        profile.positions.append(Float64(t)/Float64(UNIT))
        profile.levels.append(Float64(level)/Float64(UNIT))
    if last != UNIT or not peak:
        raise Error("Incomplete width profile")
    return profile^
