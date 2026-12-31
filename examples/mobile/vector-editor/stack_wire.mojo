"""Reorder the original selection deterministically within its layer."""
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned
from moxi_vector.stacking import Depth, STACK_LIMIT
from moxi_vector.studio import Studio

comptime RECORD = UInt8(26)
comptime TRANSFER = UInt8(52)
comptime HEADER = 6


def encode(slots: List[Int], depth: Depth) -> List[UInt8]:
    return _encode(slots,RECORD,UInt8(depth.value))


def transfer(slots: List[Int], target: Int) -> List[UInt8]:
    return _encode(slots,TRANSFER,UInt8(target))


def _encode(slots: List[Int], operation: UInt8, argument: UInt8) -> List[UInt8]:
    var data = List[UInt8](capacity=HEADER+4*len(slots))
    data.append(operation)
    data.append(argument)
    _put(data,UInt64(len(slots)),4)
    for slot in slots:
        _put(data,UInt64(slot),4)
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) < HEADER or (data[0] != TRANSFER and (data[0] != RECORD or data[1] > 3)):
        raise Error("Invalid stacking header")
    var count = Int(_unsigned(data,2,4))
    if not 1 <= count <= STACK_LIMIT or len(data) != HEADER+count*4:
        raise Error("Invalid stacking length")
    var slots = List[Int](capacity=count)
    for i in range(HEADER,len(data),4):
        slots.append(Int(_unsigned(data,i,4)))
    if slots[0] >= len(studio.marks):
        raise Error("Invalid stacking slot")
    if data[0] == TRANSFER:
        studio.transfer(slots,Int(data[1]))
        return
    var previous = studio.current_layer
    studio.current_layer = studio.marks[slots[0]].layer
    try:
        if not studio.restack(slots,Depth(Int(data[1]))):
            raise Error("Empty stack operation")
    except:
        studio.current_layer = previous
        raise Error("Invalid stack operation")
