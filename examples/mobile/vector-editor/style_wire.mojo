"""A local appearance is a paint record with no object identity, plus a source frame."""
from moxi.host_preferences import LIMIT, preference_checksum
from moxi_vector.appearance import SavedStyle
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from moxi_vector.visibility import InkBounds
import paint_wire

comptime VERSION = UInt8(1)
comptime TRAILER = 32+1+4


def encode(style: SavedStyle) raises -> List[UInt8]:
    if not style.valid():
        raise Error("Invalid saved style")
    var data = paint_wire.encode(0,style.paint)
    if len(data)+TRAILER > LIMIT:
        raise Error("Style too large")
    _put_float(data,style.frame.x0)
    _put_float(data,style.frame.y0)
    _put_float(data,style.frame.x1)
    _put_float(data,style.frame.y1)
    data.append(VERSION)
    var check = preference_checksum(data,len(data))
    _put(data,UInt64(check),4)
    return data^


def decode(data: List[UInt8]) raises -> SavedStyle:
    var n = len(data)
    if (not paint_wire.SIZE+TRAILER <= n <= LIMIT or data[n-5] != VERSION
            or _unsigned(data,2,4) or _unsigned(data,n-4,4) != UInt64(preference_checksum(data,n-4))):
        raise Error("Invalid style record")
    var at = n-TRAILER
    var record = List[UInt8](capacity=at)
    for i in range(at):
        record.append(data[i])
    var frame = InkBounds(_float(data,at),_float(data,at+8),_float(data,at+16),_float(data,at+24))
    var style = SavedStyle(paint_wire.read_paint(record),frame)
    if not style.valid():
        raise Error("Invalid style values")
    return style
