"""Exact adjacent controls on disk. Never rerun tangent fitting during replay."""
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_float64 as _float, read_unsigned as _unsigned
from moxi_vector.reshape import PathPatch, PathChange
from moxi_vector.studio import Studio
from moxi_vector.bezier import BezierKnot, BezierKind

comptime RECORD = UInt8(17)  # A legacy mark length can start with 16.
comptime HEADER = 10
comptime KNOT_BYTES = 49
comptime PAIR_BYTES = HEADER+2*KNOT_BYTES


def encode(slot: Int, patch: PathPatch) -> List[UInt8]:
    var data = List[UInt8]()
    data.append(RECORD)
    data.append(UInt8(patch.kind.value))
    _put(data,UInt64(slot),4)
    _put(data,UInt64(patch.index),4)
    if patch.kind == PathChange.PAIR or patch.kind == PathChange.REFIT:
        for i in range(2):
            var k = patch.a if i == 0 else patch.b
            data.append(UInt8(k.outgoing.value))
            _put_float(data,k.x)
            _put_float(data,k.y)
            _put_float(data,k.in_x)
            _put_float(data,k.in_y)
            _put_float(data,k.out_x)
            _put_float(data,k.out_y)
    return data^


def _knot(data: List[UInt8], i: Int) -> BezierKnot:
    return BezierKnot(_float(data,i+1),_float(data,i+9),_float(data,i+17),
                      _float(data,i+25),_float(data,i+33),_float(data,i+41),
                      BezierKind(Int(data[i])))


def decode(mut studio: Studio, data: List[UInt8]) raises:
    if len(data) < HEADER or data[0] != RECORD:
        raise Error("Missing path edit")
    var kind = PathChange(Int(data[1]))
    var slot = Int(_unsigned(data,2,4))
    var index = Int(_unsigned(data,6,4))
    var patch = PathPatch(kind,index,BezierKnot.anchor(0,0),BezierKnot.anchor(0,0))
    var controls = kind == PathChange.PAIR or kind == PathChange.REFIT
    if controls and len(data) == PAIR_BYTES:
        patch.a = _knot(data,HEADER)
        patch.b = _knot(data,HEADER+KNOT_BYTES)
    elif controls or len(data) != HEADER:
        raise Error("Wrong path edit length")
    if not studio.patch_path(slot,patch):
        raise Error("Rejected path edit")
