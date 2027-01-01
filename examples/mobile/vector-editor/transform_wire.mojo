"""One linear map with a shared pivot or an exact page pivot per mark."""
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from moxi_vector.studio import Studio
from moxi_vector.affine import Affine, WidthPolicy, Axes, Pivot
from transform import stage_transform, TransformLimits, APPLY_MARKS

comptime RECORD = UInt8(22)
comptime STRETCH_RECORD = UInt8(30)
comptime EACH_RECORD = UInt8(102)
comptime AXIS_BYTES = 25
comptime COMMON = 23
comptime PIVOT_BYTES = 16
comptime HEADER = COMMON+PIVOT_BYTES


def accepts(tag: UInt8) -> Bool:
    return tag == RECORD or tag == STRETCH_RECORD or tag == EACH_RECORD


def encode(slots: List[Int], layer: Int, t: Affine,
           pivots: List[Pivot] = List[Pivot]()) raises -> List[UInt8]:
    if (not 0 < len(slots) <= APPLY_MARKS or t.translate_x != 0 or t.translate_y != 0
            or not 0 <= layer < 64 or t.identity()):
        raise Error("Invalid transform record")
    var each = len(pivots) > 0
    if each and len(pivots) != len(slots):
        raise Error("Expected one pivot per mark")
    var stretched = each or not t.axes.identity()
    var header = (COMMON if each else HEADER)+(AXIS_BYTES if stretched else 0)
    var data = List[UInt8](capacity=header+4*len(slots)+PIVOT_BYTES*len(pivots))
    data.append(EACH_RECORD if each else (STRETCH_RECORD if stretched else RECORD))
    data.append(UInt8(layer))
    data.append(UInt8(t.width_policy.value))
    _put(data,UInt64(len(slots)),4)
    _put_float(data,t.angle)
    _put_float(data,t.scale)
    if not each:
        _put_float(data,t.pivot_x)
        _put_float(data,t.pivot_y)
    if stretched:
        _put_float(data,t.axes.x)
        _put_float(data,t.axes.y)
        _put_float(data,t.axes.shear)
        data.append(UInt8(t.axes.vertical))
    for slot in slots:
        _put(data,UInt64(slot),4)
    for pivot in pivots:
        if not pivot.valid():
            raise Error("Invalid object pivot")
        _put_float(data,pivot.x)
        _put_float(data,pivot.y)
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) < HEADER or not accepts(data[0]):
        raise Error("Invalid transform header")
    var n = Int(_unsigned(data,3,4))
    var layer = Int(data[1])
    var each = data[0] == EACH_RECORD
    var stretched = each or data[0] == STRETCH_RECORD
    var start = COMMON if each else HEADER
    var header = start+(AXIS_BYTES if stretched else 0)
    var count = n if each else 0
    if not 1 <= n <= APPLY_MARKS or len(data) != header+4*n+PIVOT_BYTES*count:
        raise Error("Invalid transform size")
    var axes = Axes(1,1,0,False)
    if stretched:
        if data[header-1] > 1:
            raise Error("Invalid shear direction")
        axes = Axes(_float(data,start),_float(data,start+8),_float(data,start+16),Bool(data[header-1]))
    var center = Pivot(0,0) if each else Pivot(_float(data,COMMON),_float(data,COMMON+8))
    var t = Affine(_float(data,7),_float(data,15),center.x,center.y,
                   WidthPolicy(Int(data[2])),axes=axes)
    var slots = List[Int](capacity=n)
    for i in range(n):
        slots.append(Int(_unsigned(data,header+4*i,4)))
    var pivots = List[Pivot](capacity=count)
    for i in range(count):
        var pos = header+4*n+PIVOT_BYTES*i
        pivots.append(Pivot(_float(data,pos),_float(data,pos+8)))
    # Layer focus changes need no journal record. Replay against the recorded layer.
    var stage = stage_transform(studio,slots,t,TransformLimits.apply(),replacing=True,layer=layer,pivots=pivots)
    studio.replace_geometry(slots,stage^,layer)
