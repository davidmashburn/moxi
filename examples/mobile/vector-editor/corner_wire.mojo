"""Store construction inputs in page units, independent of a later camera."""
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned
from moxi_vector.corners import CornerSpec, CornerStyle
from moxi_vector.studio import Studio

comptime RECORD = UInt8(27)
comptime SIZE = 9


def encode(slot: Int, spec: CornerSpec) -> List[UInt8]:
    var data = List[UInt8](capacity=SIZE)
    data.append(RECORD)
    _put(data,UInt64(slot),4)
    _put(data,UInt64(spec.vertex+1),2)
    data.append(UInt8(spec.style.value))
    data.append(UInt8(spec.size))
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) != SIZE or data[0] != RECORD:
        raise Error("Invalid corner record")
    studio.shape_corners(Int(_unsigned(data,1,4)),
                         CornerSpec(Int(_unsigned(data,5,2))-1,CornerStyle(Int(data[7])),Int(data[8])))
