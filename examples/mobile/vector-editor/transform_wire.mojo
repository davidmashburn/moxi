"""One resolved center and angle for the whole set, four bytes per identity."""
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from moxi_vector.studio import Studio
from moxi_vector.affine import Affine, WidthPolicy, Axes
from transform import stage_transform
from replica import COPY_MARKS

comptime RECORD = UInt8(22)
comptime STRETCH_RECORD = UInt8(30)
comptime AXIS_BYTES = 25
comptime HEADER = 39


def encode(slots: List[Int], layer: Int, t: Affine) raises -> List[UInt8]:
    if (not 0 < len(slots) <= COPY_MARKS or t.translate_x != 0 or t.translate_y != 0
            or not 0 <= layer < 64 or t.identity()):
        raise Error("Invalid transform record")
    var stretched = not t.axes.identity()
    var extra = AXIS_BYTES if stretched else 0
    var data = List[UInt8](capacity=HEADER+extra+4*len(slots))
    data.append(STRETCH_RECORD if stretched else RECORD)
    data.append(UInt8(layer))
    data.append(UInt8(t.width_policy.value))
    _put(data,UInt64(len(slots)),4)
    _put_float(data,t.angle)
    _put_float(data,t.scale)
    _put_float(data,t.pivot_x)
    _put_float(data,t.pivot_y)
    if stretched:
        _put_float(data,t.axes.x)
        _put_float(data,t.axes.y)
        _put_float(data,t.axes.shear)
        data.append(UInt8(t.axes.vertical))
    for slot in slots:
        _put(data,UInt64(slot),4)
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) < HEADER or (data[0] != RECORD and data[0] != STRETCH_RECORD):
        raise Error("Invalid transform header")
    var n = Int(_unsigned(data,3,4))
    var layer = Int(data[1])
    var stretched = data[0] == STRETCH_RECORD
    var header = HEADER+AXIS_BYTES if stretched else HEADER
    if not 1 <= n <= COPY_MARKS or len(data) != header+4*n:
        raise Error("Invalid transform size")
    var axes = Axes(1,1,0,False)
    if stretched:
        if data[header-1] > 1:
            raise Error("Invalid shear direction")
        axes = Axes(_float(data,HEADER),_float(data,HEADER+8),_float(data,HEADER+16),Bool(data[header-1]))
    var t = Affine(_float(data,7),_float(data,15),_float(data,23),_float(data,31),
                       WidthPolicy(Int(data[2])),axes=axes)
    var slots = List[Int](capacity=n)
    for i in range(n):
        slots.append(Int(_unsigned(data,header+4*i,4)))
    # Layer focus changes need no journal record. Replay against the recorded layer.
    var stage = stage_transform(studio,slots,t,replacing=True,layer=layer)
    studio.replace_geometry(slots,stage^,layer)
