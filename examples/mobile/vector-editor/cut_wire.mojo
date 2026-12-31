"""A recovery record stores canonical cut intervals, independent of input rate."""
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from moxi_vector.studio import Studio
from moxi_vector.trim import Gap, MAX_CUTS

comptime RECORD = UInt8(47)
comptime ROW = 20


def encode(gaps: List[Gap]) -> List[UInt8]:
    var data = List[UInt8](capacity=3+ROW*len(gaps))
    data.append(RECORD)
    _put(data,UInt64(len(gaps)),2)
    for g in gaps:
        _put(data,UInt64(g.slot),4)
        _put_float(data,g.first)
        _put_float(data,g.last)
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) < 3 or data[0] != RECORD:
        raise Error("Invalid cut header")
    var n = Int(_unsigned(data,1,2))
    if not 1 <= n <= MAX_CUTS or len(data) != 3+ROW*n:
        raise Error("Invalid cut size")
    var gaps = List[Gap](capacity=n)
    for i in range(n):
        var at = 3+i*ROW
        gaps.append(Gap(Int(_unsigned(data,at,4)),_float(data,at+4),_float(data,at+12)))
    studio.cut_ink(gaps)
