"""Record the chosen endpoint pair so replay never needs to break distance ties."""
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned
from moxi_vector.studio import Studio

comptime RECORD = UInt8(21)
comptime CUT = UInt8(4)
comptime COMPOUND = 5
comptime FLIP_FRONT = 6
comptime REVERSE_LOOP = 7
comptime BREAK_APART = 8
comptime FILL_RULE = 9
comptime SIZE = 10


def encode(slot: Int, other: Int, ends: Int = Int(CUT)) -> List[UInt8]:
    var data = List[UInt8](capacity=SIZE)
    data.append(RECORD)
    data.append(UInt8(ends))
    _put(data,UInt64(slot),4)
    _put(data,UInt64(other),4)
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) != SIZE or data[0] != RECORD or data[1] > FILL_RULE:
        raise Error("Invalid contour command")
    var slot = Int(_unsigned(data,2,4))
    var other = Int(_unsigned(data,6,4))
    if data[1] == FILL_RULE:
        if other:
            raise Error("Unexpected fill rule operand")
        studio.toggle_fill_rule(slot)
    elif data[1] == BREAK_APART:
        if other:
            raise Error("Unexpected Break Apart operand")
        studio.break_apart(slot)
    elif data[1] == REVERSE_LOOP:
        _ = studio.reverse_loop(slot,other)
    elif data[1] == COMPOUND or data[1] == FLIP_FRONT:
        studio.make_compound(slot,other,data[1] == FLIP_FRONT)
    elif data[1] == CUT:
        studio.cut_outline(slot,other)
    else:
        studio.join_outlines(slot,other,Int(data[1]))
