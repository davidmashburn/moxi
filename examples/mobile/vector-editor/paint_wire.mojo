"""A single path appearance, including the latent stroke weight of a fill."""
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from moxi_vector.gradient import Gradient, MAX_INTERIOR
from moxi_vector.studio import Studio, PathPaint

comptime RECORD = UInt8(23)
comptime SIZE = 18
comptime BOTH = UInt8(45)
comptime GRADIENT = UInt8(46)
comptime RADIAL = UInt8(48)
comptime LINEAR_STOPS = UInt8(50)
comptime RADIAL_STOPS = UInt8(51)
# Bit seven of the optional count announces one transparency byte per
# stop, including both endpoints. Legacy opaque payloads stay identical.
comptime FADES = UInt8(128)
comptime RAMP_BYTES = 36
comptime RADIAL_BYTES = RAMP_BYTES+16


def ramp_bytes(radial: Bool, count: Int = 0, fades: Bool = False) -> Int:
    var table = 1+12*count if count or fades else 0
    return (RADIAL_BYTES if radial else RAMP_BYTES)+table+(2+count if fades else 0)


def stored_bytes(ramp: Gradient) -> Int:
    return ramp_bytes(ramp.radial,ramp.stops.count(),Bool(ramp.stops.fades))


def put_ramp(mut data: List[UInt8], ramp: Gradient):
    _put(data,UInt64(ramp.end),4)
    _put_float(data,ramp.x)
    _put_float(data,ramp.y)
    _put_float(data,ramp.u)
    _put_float(data,ramp.v)
    if ramp.radial:
        _put_float(data,ramp.sx)
        _put_float(data,ramp.sy)
    var n = ramp.stops.count()
    if ramp.stops.needs_table():
        data.append(UInt8(n) | (FADES if ramp.stops.fades else UInt8(0)))
        for i in range(n):
            _put_float(data,ramp.stops.offsets[i])
            _put(data,UInt64(ramp.stops.colors[i]),4)
        if ramp.stops.fades:
            _put(data,ramp.stops.fades,n+2)


def read_ramp(data: List[UInt8], at: Int, radial: Bool = False, multi: Bool = False) raises -> Gradient:
    if at < 0 or at+ramp_bytes(radial) > len(data):
        raise Error("Truncated gradient")
    var ramp = Gradient(UInt32(_unsigned(data,at,4)),_float(data,at+4),_float(data,at+12),
                      _float(data,at+20),_float(data,at+28))
    if radial:
        ramp.radial = True
        ramp.sx = _float(data,at+36)
        ramp.sy = _float(data,at+44)
    if multi:
        var index = at+ramp_bytes(radial)
        if index >= len(data) or not data[index]:
            raise Error("Missing stop count")
        var n = Int(data[index] & ~FADES)
        var fades = Bool(data[index] & FADES)
        if n > MAX_INTERIOR or at+ramp_bytes(radial,n,fades) > len(data):
            raise Error("Invalid stop count")
        for i in range(n):
            var pos = index+1+12*i
            ramp.stops.insert(i,_float(data,pos),UInt32(_unsigned(data,pos+8,4)))
        if fades:
            ramp.stops.fades = _unsigned(data,index+1+12*n,n+2)
            if not ramp.stops.fades:
                raise Error("Redundant gradient alpha")
    if not ramp.valid():
        raise Error("Invalid gradient")
    return ramp


def encode(slot: Int, paint: PathPaint) -> List[UInt8]:
    var data = List[UInt8](capacity=SIZE+(4+stored_bytes(paint.ramp) if paint.ramp.end else (4 if paint.outline else 0)))
    if paint.ramp.stops.needs_table():
        data.append(RADIAL_STOPS if paint.ramp.radial else LINEAR_STOPS)
    else:
        data.append(RADIAL if paint.ramp.radial else GRADIENT if paint.ramp.end else (BOTH if paint.outline else RECORD))
    data.append(UInt8(paint.filled))
    _put(data,UInt64(slot),4)
    _put(data,UInt64(paint.color),4)
    _put_float(data,paint.width)
    if paint.outline or paint.ramp.end:
        _put(data,UInt64(paint.outline),4)
    if paint.ramp.end:
        put_ramp(data,paint.ramp)
    return data^


def read_paint(data: List[UInt8]) raises -> PathPaint:
    if len(data) < SIZE:
        raise Error("Truncated paint record")
    var multi = data[0] == LINEAR_STOPS or data[0] == RADIAL_STOPS
    var both = len(data) == SIZE+4 and data[0] == BOTH
    var radial = data[0] == RADIAL_STOPS or data[0] == RADIAL
    var gradient = radial or multi or data[0] == GRADIENT
    if not gradient and not both and (len(data) != SIZE or data[0] != RECORD or data[1] > 1):
        raise Error("Invalid paint record")
    var value = PathPaint(UInt32(_unsigned(data,6,4)),_float(data,10),data[1] == 1)
    if gradient:
        value.ramp = read_ramp(data,SIZE+4,radial,multi)
        if len(data) != SIZE+4+stored_bytes(value.ramp):
            raise Error("Incorrect gradient length")
    if both or gradient:
        value.outline = UInt32(_unsigned(data,SIZE,4))
        if data[1] != 1 or (both and not value.outline):
            raise Error("Invalid border paint")
    return value


def decode(mut studio: Studio, data: List[UInt8]) raises:
    var value = read_paint(data)
    studio.set_path_paint(Int(_unsigned(data,2,4)),value)
