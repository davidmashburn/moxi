"""One authored gesture and its page axes, regardless of reflection count."""
from moxi_vector.wire import append_float64 as _put_float, read_float64 as _float, read_unsigned as _unsigned
from moxi_vector.archive import ArchiveLimits, mark_frame_bytes, append_mark_frame, decode_mark_at
from moxi_vector.drawing_svg import DRAWING_SVG_MAX_MARK_POINTS
from moxi_vector.studio import Studio
from moxi_vector.fill import fill_valid
from moxi_vector.symmetry import Mirror, reflect_gesture, expand_gesture, MAX_SOURCE, MIN_SPOKES, MAX_SPOKES, MAX_TILT
import base

comptime RADIAL = UInt8(43)
comptime RADIAL_BEHIND = UInt8(44)
comptime BEHIND = UInt8(41)
comptime RECORD = UInt8(31)
# On radial records the high bit pairs each rotation with a reflection.
comptime PAIRED = UInt8(128)
# Custom axes reuse the two page dimensions for the pivot. A biased,
# signed whole-degree angle follows the header. Old records are unchanged.
comptime CUSTOM = UInt8(128)
comptime HEADER = 19
# Accommodate the largest pressure stroke or 4,096 fully controlled knots.
comptime LIMIT = HEADER+MAX_SOURCE*24+128


def encode(stage: Studio, mode: Mirror, layer: Int, width: Float64, height: Float64, behind: Bool = False,
           cx: Float64 = 0, cy: Float64 = 0, tilt: Optional[Int] = None) raises -> List[UInt8]:
    if len(stage.marks) != 1 or not 0 <= layer < 64:
        raise Error("Invalid gesture")
    ref mark = stage.marks[0]
    var path = mark.curve >= 0
    var payload = List[UInt8]()
    var size: Int
    if path:
        payload = base.pen_record(stage,0)
        size = len(payload)
    else:
        size = mark_frame_bytes(mark,ArchiveLimits(max_points_per_mark=DRAWING_SVG_MAX_MARK_POINTS))
    if HEADER+size > LIMIT and (path or not behind or mode != Mirror.OFF):
        raise Error("Mirrored gesture too large")
    var data = List[UInt8](capacity=HEADER+size+Int(Bool(tilt)))
    if tilt:
        if (not Mirror.X.value <= mode.value <= Mirror.BOTH.value or not -MAX_TILT <= tilt.value() <= MAX_TILT
                or not (Float64(0) <= cx <= 1e5 and Float64(0) <= cy <= 1e5)):
            raise Error("Invalid mirror axis")
        data.append(BEHIND if behind else RECORD)
        data.append(CUSTOM | UInt8(mode.value))
    elif mode.rotating():
        if not MIN_SPOKES <= mode.sectors() <= MAX_SPOKES:
            raise Error("Invalid radial count")
        data.append(RADIAL_BEHIND if behind else RADIAL)
        data.append(UInt8(mode.sectors()) | (PAIRED if mode.paired() else UInt8(0)))
    else:
        data.append(BEHIND if behind else RECORD)
        data.append(UInt8(mode.value))
    data.append(UInt8(layer))
    var pivot = mode.rotating() or Bool(tilt)
    _put_float(data,cx if pivot else width)
    _put_float(data,cy if pivot else height)
    if tilt:
        data.append(UInt8(tilt.value()+MAX_TILT))
    if path:
        data.extend(payload^)
    else:
        append_mark_frame(data,mark,ArchiveLimits(max_points_per_mark=DRAWING_SVG_MAX_MARK_POINTS))
    return data^


def decode(mut book: Studio, data: List[UInt8]) raises:
    var radial = len(data) > HEADER and (data[0] == RADIAL or data[0] == RADIAL_BEHIND)
    if (len(data) <= HEADER or (not radial and data[0] != RECORD and data[0] != BEHIND)
            or (radial and not MIN_SPOKES <= Int(data[1] & ~PAIRED) <= MAX_SPOKES)
            or not book.editable(Int(data[2]))):
        raise Error("Invalid brush record")
    var stage = Studio()
    var behind = data[0] == BEHIND or data[0] == RADIAL_BEHIND
    var custom = not radial and (data[1] & CUSTOM) != 0
    var header = HEADER+Int(custom)
    if custom and (len(data) <= header or not 1 <= Int(data[1] ^ CUSTOM) <= Mirror.BOTH.value
                   or Int(data[HEADER]) > MAX_TILT*2):
        raise Error("Invalid mirror axis")
    var path = (len(data)-header)%8 == 3 and data[header] == base.PEN
    if len(data) > LIMIT+Int(custom) and (path or not behind or data[1] != 0):
        raise Error("Oversized brush record")
    if path:
        var payload = List[UInt8](capacity=len(data)-header)
        for i in range(header,len(data)):
            payload.append(data[i])
        base.read_pen(stage,payload,True)
    else:
        # Validate in place so a long underpainting needs no payload copy.
        if len(data)-header < 4 or Int(_unsigned(data,header,4)) != len(data)-header:
            raise Error("Trailing brush data")
        stage.append_mark(decode_mark_at(
            data, header, ArchiveLimits(max_points_per_mark=DRAWING_SVG_MAX_MARK_POINTS),
        ))
    var w = _float(data,3)
    var h = _float(data,11)
    if radial:
        expand_gesture(stage,Mirror.radial(Int(data[1] & ~PAIRED),(data[1] & PAIRED) != 0),w,h)
    elif custom:
        expand_gesture(stage,Mirror(Int(data[1] ^ CUSTOM)),w,h,Int(data[HEADER])-MAX_TILT)
    elif behind and data[1] == 0:
        ref mark = stage.marks[0]
        if (not (Float64(1) <= w <= 1e5 and Float64(1) <= h <= 1e5) or mark.layer != 0
                or (mark.curve < 0 and mark.filled and not fill_valid(mark.points))):
            raise Error("Invalid underpainting")
    else:
        reflect_gesture(stage,Mirror(Int(data[1])),w,h)
    book.append_group(stage^,Int(data[2]),behind)
