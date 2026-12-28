"""Journal resolved widths so a future profile change cannot change the artwork."""
from moxi_vector.archive import _put, _put_float, _unsigned, _float
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio
from moxi_vector.widths import WidthEdit, WIDTH_LIMIT

comptime RECORD = UInt8(20)
comptime TO_INK = UInt8(56)
comptime WARP_INK = UInt8(59)
comptime REDUCE = UInt8(60)
comptime SAMPLE = 24
comptime HEADER = 9


def encode(edit: WidthEdit) -> List[UInt8]:
    var data = List[UInt8](capacity=HEADER+8*len(edit.widths))
    data.append(RECORD)
    _put(data,UInt64(edit.slot),4)
    _put(data,UInt64(len(edit.widths)),4)
    for width in edit.widths:
        _put_float(data,width)
    return data^


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) < HEADER or data[0] != RECORD:
        raise Error("Invalid width record")
    var slot = Int(_unsigned(data,1,4))
    var n = Int(_unsigned(data,5,4))
    if not 1 <= n <= WIDTH_LIMIT or len(data) != HEADER+8*n:
        raise Error("Invalid width count")
    var widths = List[Float64](capacity=n)
    for i in range(n):
        widths.append(_float(data,HEADER+8*i))
    if not studio.edit_widths(WidthEdit(slot,widths^)):
        raise Error("Invalid width edit")


def reduction(slot: Int, count: Int, mask: List[UInt8]) -> List[UInt8]:
    var data = List[UInt8](capacity=HEADER+len(mask))
    data.append(REDUCE)
    _put(data,UInt64(slot),4)
    _put(data,UInt64(count),4)
    for byte in mask:
        data.append(byte)
    return data^


def read_reduction(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) <= HEADER or data[0] != REDUCE:
        raise Error("Missing pressure mask")
    var slot = Int(_unsigned(data,1,4))
    var n = Int(_unsigned(data,5,4))
    if (not 3 <= n <= WIDTH_LIMIT or len(data) != HEADER+(n+7)//8
            or not 0 <= slot < len(studio.marks) or len(studio.marks[slot].points) != n):
        raise Error("Invalid pressure mask length")
    var mask = List[UInt8](capacity=len(data)-HEADER)
    for i in range(HEADER,len(data)):
        mask.append(data[i])
    studio.simplify_stroke(slot,mask)


def ink(slot: Int, points: List[InkVertex], operation: UInt8 = TO_INK) -> List[UInt8]:
    var data = List[UInt8](capacity=HEADER+SAMPLE*len(points))
    data.append(operation)
    _put(data,UInt64(slot),4)
    _put(data,UInt64(len(points)),4)
    for p in points:
        _put_float(data,p.x)
        _put_float(data,p.y)
        _put_float(data,p.width)
    return data^


def read_ink(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) < HEADER or (data[0] != TO_INK and data[0] != WARP_INK):
        raise Error("Invalid ink header")
    var slot = Int(_unsigned(data,1,4))
    var n = Int(_unsigned(data,5,4))
    if not 1 <= n <= WIDTH_LIMIT or len(data) != HEADER+SAMPLE*n:
        raise Error("Invalid sample count")
    var points = List[InkVertex](capacity=n)
    for i in range(n):
        var k = HEADER+SAMPLE*i
        points.append(InkVertex(_float(data,k),_float(data,k+8),_float(data,k+16)))
    if data[0] == WARP_INK:
        studio.warp_stroke(slot,points^)
    else:
        studio.to_ink(slot,points^)
