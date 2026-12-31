"""Sparse absolute anchor changes. Ordinary moves need no handle payload."""
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from moxi_vector.anchor_set import AnchorSet, at_position, copy_geometry
from moxi_vector.bezier import BezierKind, BezierKnot
from moxi_vector.studio import Studio, MAX_PATH_KNOTS

comptime RECORD = UInt8(76)
comptime HANDLES = UInt8(77)
comptime KINDS = UInt8(78)
comptime TO_LINE = 1 << 13
comptime TO_CURVE = 1 << 14
comptime KIND_MASK = TO_LINE | TO_CURVE
comptime INDEX_MASK = TO_LINE-1
comptime HEADER = 9
comptime ENTRY = 18
comptime EXPLICIT = 1 << 15
comptime HANDLE_BYTES = 32


def _explicit(source: BezierKnot, p: BezierKnot) -> Bool:
    # A new point may be valid even when simply translating its former
    # handles to the new position would have put them out of range.
    try:
        return p != at_position(source,p.x,p.y)
    except:
        return True


def encode(book: Studio, slot: Int, edit: AnchorSet) raises -> List[UInt8]:
    if not book.can_touch(slot) or book.marks[slot].curve < 0 or not edit.changed:
        raise Error("No points moved")
    ref source = book.curves[Int(book.marks[slot].curve)]
    if source.count() != edit.path.count():
        raise Error("Changed path")
    var data = List[UInt8](capacity=HEADER+ENTRY*edit.changed)
    data.append(RECORD)
    _put(data,UInt64(slot),4)
    _put(data,UInt64(source.count()),2)
    _put(data,UInt64(edit.changed),2)
    var count = 0
    for i in range(source.count()):
        var p = edit.path._knots[i]
        var old = source._knots[i]
        if p == old:
            continue
        if not p.valid() or p.loop != old.loop:
            raise Error("Invalid point edit")
        var flags = 0
        if p.outgoing != old.outgoing:
            if i >= source.segment_count():
                raise Error("Missing outgoing edge")
            flags = TO_LINE if p.outgoing == BezierKind.LINE else TO_CURVE
            old.outgoing = p.outgoing
            data[0] = KINDS
        var explicit = _explicit(old,p)
        _put(data,UInt64(i+flags+(EXPLICIT if explicit else 0)),2)
        _put_float(data,p.x)
        _put_float(data,p.y)
        if explicit:
            if data[0] != KINDS:
                data[0] = HANDLES
            _put_float(data,p.in_x)
            _put_float(data,p.in_y)
            _put_float(data,p.out_x)
            _put_float(data,p.out_y)
        count += 1
    if count != edit.changed:
        raise Error("Stale point count")
    return data^


def decode(mut book: Studio, data: List[UInt8]) raises:
    if len(data) < HEADER or (data[0] != RECORD and data[0] != HANDLES and data[0] != KINDS):
        raise Error("Invalid point edit")
    var slot = Int(_unsigned(data,1,4))
    var n = Int(_unsigned(data,5,2))
    var count = Int(_unsigned(data,7,2))
    var extra = len(data)-HEADER-ENTRY*count
    if (not 1 <= count <= n <= MAX_PATH_KNOTS or not 0 <= extra <= HANDLE_BYTES*count
            or extra%HANDLE_BYTES or (data[0] != KINDS and (data[0] == HANDLES) != Bool(extra))
            or not 0 <= slot < len(book.marks) or book.marks[slot].curve < 0):
        raise Error("Invalid point edit target")
    ref source = book.curves[Int(book.marks[slot].curve)]
    if source.count() != n:
        raise Error("Stale point edit")
    var path = copy_geometry(source)
    var previous = -1
    var changed_kind = False
    var pos = HEADER
    for _ in range(count):
        if pos+ENTRY > len(data):
            raise Error("Truncated point edit")
        var index = Int(_unsigned(data,pos,2))
        var i = index & INDEX_MASK
        if not previous < i < n:
            raise Error("Unordered point edit")
        var x = _float(data,pos+2)
        var y = _float(data,pos+10)
        pos += ENTRY
        var p = source._knots[i]
        var flags = index & KIND_MASK
        if flags:
            if data[0] != KINDS or flags == KIND_MASK or i >= source.segment_count():
                raise Error("Invalid edge conversion")
            p.outgoing = BezierKind.LINE if flags == TO_LINE else BezierKind.CUBIC
            if p.outgoing == source._knots[i].outgoing:
                raise Error("Stale edge conversion")
            changed_kind = True
        var basis = p
        if index & EXPLICIT:
            if data[0] == RECORD or pos+HANDLE_BYTES > len(data):
                raise Error("Truncated control points")
            p.x = x
            p.y = y
            p.in_x = _float(data,pos)
            p.in_y = _float(data,pos+8)
            p.out_x = _float(data,pos+16)
            p.out_y = _float(data,pos+24)
            pos += HANDLE_BYTES
            if not p.valid() or not _explicit(basis,p):
                raise Error("Invalid control points")
        else:
            p = at_position(p,x,y)
        if p == source._knots[i]:
            raise Error("Redundant point edit")
        path._knots[i] = p
        previous = i
    if data[0] == KINDS and not changed_kind:
        raise Error("Missing edge conversion")
    if pos != len(data):
        raise Error("Trailing point data")
    book.warp_path(slot,path^)
