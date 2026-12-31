"""One-axis absolute positions. Replay is independent of sorting and page size."""
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_float64 as _float, read_unsigned as _unsigned
from moxi_vector.arrange import MAX_ARRANGE
from moxi_vector.studio import Studio, AxisPlacement

comptime RECORD = UInt8(18)
comptime HEADER = 6
comptime ENTRY = 12


def encode(targets: List[AxisPlacement], vertical: Bool) -> List[UInt8]:
    var data = List[UInt8](capacity=HEADER+ENTRY*len(targets))
    data.append(RECORD)
    data.append(UInt8(1 if vertical else 0))
    _put(data,UInt64(len(targets)),4)
    for target in targets:
        _put(data,UInt64(target.slot),4)
        _put_float(data,target.value)
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) < HEADER or data[0] != RECORD or data[1] > 1:
        raise Error("Invalid arrangement header")
    var count = Int(_unsigned(data,2,4))
    if not 1 <= count <= MAX_ARRANGE or len(data) != HEADER+count*ENTRY:
        raise Error("Invalid arrangement length")
    var targets = List[AxisPlacement](capacity=count)
    for pos in range(HEADER,len(data),ENTRY):
        targets.append(AxisPlacement(Int(_unsigned(data,pos,4)),_float(data,pos+4)))
    if targets[0].slot >= len(studio.marks):
        raise Error("Missing arrangement slot")
    var previous = studio.current_layer
    studio.current_layer = studio.marks[targets[0].slot].layer
    if not studio.place_axis(targets,data[1] == 1):
        studio.current_layer = previous
        raise Error("Invalid arrangement")
