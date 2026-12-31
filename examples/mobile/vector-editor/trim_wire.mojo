"""Keep fractional sample indices, independent of viewport and pointer precision."""
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from moxi_vector.studio import Studio
from moxi_vector.trim import Span

comptime RECORD = UInt8(39)
comptime SIZE = 22


def encode(slot: Int, span: Span) -> List[UInt8]:
    var data = List[UInt8](capacity=SIZE)
    data.append(RECORD)
    _put(data,UInt64(slot),4)
    data.append(UInt8(span.keep))
    _put_float(data,span.first)
    _put_float(data,span.last)
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) != SIZE or data[0] != RECORD or data[5] > 1:
        raise Error("Invalid stroke trim")
    studio.trim_stroke(Int(_unsigned(data,1,4)),Span(_float(data,6),_float(data,14),data[5] != 0))
