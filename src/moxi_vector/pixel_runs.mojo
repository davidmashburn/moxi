"""Bounded lossless tile spans shared by recovery and editable interchange.

Encode changed samples in sorted row spans. A snapshot uses the same
representation against transparent black, including any invisible RGB.
The caller owns the envelope, tile budget and publication transaction.
"""
from std.collections import Dict, List
from std.utils import StaticTuple
from moxi.pixel_tiles import PixelPlane, TILE_SIDE, MAX_SIDE
from .pixel_prediction import predict_rgb, restore_rgb
from .wire import append_unsigned as _put, read_unsigned as _unsigned


comptime TILE_HEADER = 6
comptime RUN_HEADER = 4
comptime LITERAL = 0
comptime SHARED_ALPHA = 1 << 14
comptime REPEATED = 1 << 15
comptime SHARED_RGB = REPEATED | SHARED_ALPHA
comptime MODE_MASK = REPEATED | SHARED_ALPHA
comptime COUNT_MASK = SHARED_ALPHA-1
comptime SAMPLES = TILE_SIDE*TILE_SIDE

# In a recovery tile with this count flag, the low seven span bits
# give width, the next six hold height minus one and bit 13 is reserved.
# Old readers reject the flagged count before writing any tile samples.
comptime _ROW_SPANS = 1 << 15
comptime _HEIGHT_SHIFT = 7
comptime _WIDTH_MASK = (1 << _HEIGHT_SHIFT)-1
# A reserved count, without the row flag. Never valid in a live patch.
comptime PREDICTED_RGB = 1 << 14


def set_field(mut data: List[UInt8], offset: Int, value: Int, count: Int) raises:
    if (count != 2 and count != 4) or not 0 <= offset <= len(data)-count or not 0 <= value < 1 << (8*count):
        raise Error("Invalid pixel count field")
    for i in range(count):
        data[offset+i] = UInt8((value >> (8*i)) & 255)


def reserve_span(data: List[UInt8], extra: Int, limit: Int) raises:
    if limit < len(data) or not 0 <= extra <= limit-len(data):
        raise Error("Pixel spans exceed the byte limit")


def _span_bytes(mode: Int, n: Int) -> Int:
    if mode == REPEATED:
        return 4
    if mode == SHARED_ALPHA:
        return 1+3*n
    if mode == SHARED_RGB:
        return 3+n
    return 4*n


comptime _Plan = StaticTuple[UInt16,TILE_SIDE]


@fieldwise_init
struct _Choice(ImplicitlyCopyable):
    """Cheapest suffix that starts with a span of this mode."""
    var mode: Int
    var end: Int
    var cost: Int

    def extend(mut self, stop: Int, single: Int, matches: Bool, stride: Int):
        # Prepending a matching sample adds the same number of bytes for
        # every possible endpoint, so only the previous best can win.
        if matches and self.cost+stride <= single:
            self.cost += stride
        else:
            self.end = stop
            self.cost = single

    def consider(mut self, candidate: Self):
        if candidate.cost < self.cost or (candidate.cost == self.cost and candidate.end > self.end):
            self = candidate


def _plan(mut codes: _Plan, colors: List[UInt32], first: Int, stop: Int):
    """Minimize journal bytes over a contiguous row in linear time."""
    # All four modes cost eight bytes at length one. Repeated wins
    # singleton ties because shared components need at least two samples.
    comptime one = RUN_HEADER+4
    var same = _Choice(REPEATED,stop,one)
    var alpha = _Choice(SHARED_ALPHA,stop,one)
    var rgb = _Choice(SHARED_RGB,stop,one)
    var raw = _Choice(LITERAL,stop,one)
    var cost = one
    codes[stop-1] = UInt16(REPEATED | 1)
    for i in range(stop-2,first-1,-1):
        var diff = colors[i] ^ colors[i+1]
        same.extend(i+1,cost+one,diff == 0,0)
        alpha.extend(i+1,cost+one,(diff & 255) == 0,3)
        rgb.extend(i+1,cost+one,(diff >> 8) == 0,1)
        raw.extend(i+1,cost+one,True,4)
        var best = same
        best.consider(alpha)
        best.consider(rgb)
        best.consider(raw)
        cost = best.cost
        codes[i] = UInt16(best.mode | (best.end-i))


def write_tile(plane: PixelPlane, index: Int, mut data: List[UInt8],
               mut colors: List[UInt32], limit: Int, stored: Bool = False,
               recovery: Bool = False, repeat_rows: Bool = False) raises -> Bool:
    """Append a pending change by index or a snapshot by stored tile key.

    Editable SVG requires the canonical one-span encoding. Only recovery
    records may subdivide contiguous samples into cheaper adjacent spans.
    When requested, fold identical single-span rows in place before
    reserving more bytes. An exact-fit limit need only cover final bytes.
    """
    if repeat_rows and not recovery:
        raise Error("Repeated rows require recovery encoding")
    var prior = UInt64(0)
    var field = 0
    var extended = False
    var codes = _Plan(0)
    var bounds = plane.stored_bounds(index) if stored else plane.pending_bounds(index)
    var start = len(data)
    var runs = 0
    for row in range(bounds.bottom-bounds.y):
        var mask, same = (plane.compare_stored_row(index,row,colors) if stored
                          else plane.compare_pending_row(index,row,colors))
        # The scratch row still held the preceding samples. Equal colors
        # alone are insufficient for patches, which can differ in coverage.
        if prior and prior == mask and same:
            var old = Int(_unsigned(data,field,2))
            set_field(data,field,old+(1 << _HEIGHT_SHIFT),2)
            extended = True
            continue
        var coverage = mask
        prior = 0
        var before = runs
        var row_start = len(data) if runs else start+TILE_HEADER
        var x = 0
        while mask:
            if not (mask & 1):
                x += 1
                mask >>= 1
                continue
            var color = colors[x]
            if not runs:
                reserve_span(data,TILE_HEADER,limit)
                _put(data,UInt64(bounds.x//TILE_SIDE),2)
                _put(data,UInt64(bounds.y//TILE_SIDE),2)
                _put(data,0,2)
            var first = x
            var changed: UInt32 = 0
            var repeats = False
            var shared = False
            var previous = color
            x += 1
            mask >>= 1
            while mask & 1:
                var sample = colors[x]
                if recovery:
                    var diff = previous ^ sample
                    repeats |= diff == 0
                    shared |= (diff & 255) == 0 or (diff >> 8) == 0
                    previous = sample
                changed |= color ^ sample
                x += 1
                mask >>= 1
            var n = x-first
            var mode = LITERAL
            if not changed:
                mode = REPEATED
            elif not (changed & 255):
                mode = SHARED_ALPHA
            elif not (changed >> 8):
                mode = SHARED_RGB
            # Two spans cost at least 16 bytes. A literal needs adjacent
            # samples sharing a component to improve. A shared-component
            # span already uses that saving and needs an exact repeat.
            var can_split = shared if mode == LITERAL else repeats and mode != REPEATED
            if n >= 4 and can_split:
                _plan(codes,colors,first,x)
            else:
                codes[first] = UInt16(n | mode)
            while first < x:
                var code = Int(codes[first])
                n = code & COUNT_MASK
                mode = code & MODE_MASK
                color = colors[first]
                var offset = row*TILE_SIDE+first
                reserve_span(data,RUN_HEADER+_span_bytes(mode,n),limit)
                _put(data,UInt64(offset),2)
                _put(data,UInt64(n | mode),2)
                if mode == REPEATED:
                    _put(data,UInt64(color),4)
                elif mode == SHARED_ALPHA:
                    data.append(UInt8(color & 255))
                    for col in range(first,first+n):
                        _put(data,UInt64(colors[col] >> 8),3)
                elif mode == SHARED_RGB:
                    _put(data,UInt64(color >> 8),3)
                    for col in range(first,first+n):
                        data.append(UInt8(colors[col] & 255))
                else:
                    for col in range(first,first+n):
                        _put(data,UInt64(colors[col]),4)
                runs += 1
                first += n
        # A second span cannot be reordered past the decoder's cursor.
        if repeat_rows and runs == before+1:
            prior = coverage
            field = row_start+2
    if runs:
        set_field(data,start+4,runs | (_ROW_SPANS if extended else 0),2)
    return runs != 0


def _detailed(plane: PixelPlane, key: Int, mut colors: List[UInt32]) raises -> Bool:
    # A hint for ordering the two candidates. Sparse or repeated rows
    # can be cheaper than even the smallest predicted tile.
    var box = plane.stored_bounds(key)
    if box.right-box.x != TILE_SIDE or box.bottom-box.y != TILE_SIDE:
        return False
    if plane.stored_row(key,0,colors) != ~UInt64(0):
        return False
    var mask, same = plane.compare_stored_row(key,1,colors)
    return not same and mask == ~UInt64(0) and colors[0] != colors[1]


def _beats_spans(plane: PixelPlane, key: Int, mut colors: List[UInt32], size: Int) raises -> Bool:
    """Prove a strict win for an already encoded, fully opaque tile."""
    # A distinct row costs at least eight bytes for the first color
    # and three per transition. Shared-alpha runs pay three per sample,
    # constant runs have no transitions and a new run costs at least
    # eight. Ignore the final 15 transitions for a conservative bound.
    comptime assert TILE_SIDE == 64
    var lower = 0
    for y in range(TILE_SIDE):
        var _, same = plane.compare_stored_row(key,y,colors)
        if y and same:
            continue
        var changes = SIMD[DType.uint32,16](0)
        comptime for i in range(0,48,16):
            var left = colors.unsafe_ptr().unsafe_load[width=16](i)
            var right = colors.unsafe_ptr().unsafe_load[width=16](i+1)
            changes += left.ne(right).cast[DType.uint32]()
        lower += 8+3*Int(changes.reduce_add())
        if lower > size:
            return True
    return False


struct SnapshotWriter(Movable):
    """Compare two bounded candidates before charging the record limit."""
    var spans: List[UInt8]
    var prediction: List[UInt8]
    var colors: List[UInt32]

    def __init__(out self):
        self.spans = List[UInt8]()
        self.prediction = List[UInt8]()
        self.colors = List[UInt32](length=TILE_SIDE,fill=0)

    def write(mut self, plane: PixelPlane, key: Int, mut data: List[UInt8], limit: Int) raises:
        # At worst one four-byte literal and one header per sample.
        comptime ceiling = TILE_HEADER+SAMPLES*(RUN_HEADER+4)
        var room = limit-len(data)-TILE_HEADER
        var first = _detailed(plane,key,self.colors)
        var won = False
        if first:
            # One shared-alpha run per row always fits a full opaque
            # tile. A larger prediction can never improve on that.
            comptime maximum = TILE_SIDE*(RUN_HEADER+1+3*TILE_SIDE)
            if not predict_rgb(plane,key,self.prediction,min(room,maximum-1)):
                if not write_tile(plane,key,data,self.colors,limit,True,recovery=True,repeat_rows=True):
                    raise Error("Empty stored tile")
                return
            won = _beats_spans(plane,key,self.colors,len(self.prediction))
        if not won:
            self.spans.clear()
            if not write_tile(plane,key,self.spans,self.colors,ceiling,True,recovery=True,repeat_rows=True):
                raise Error("Empty stored tile")
            var cap = min(room,len(self.spans)-TILE_HEADER-1)
            if first:
                won = len(self.prediction) <= cap
            else:
                won = predict_rgb(plane,key,self.prediction,cap)
            if not won:
                reserve_span(data,len(self.spans),limit)
                for byte in self.spans:
                    data.append(byte)
                return
        reserve_span(data,TILE_HEADER+len(self.prediction),limit)
        var bounds = plane.stored_bounds(key)
        _put(data,UInt64(bounds.x//TILE_SIDE),2)
        _put(data,UInt64(bounds.y//TILE_SIDE),2)
        _put(data,PREDICTED_RGB,2)
        for byte in self.prediction:
            data.append(byte)


def read_tiles(mut plane: PixelPlane, data: List[UInt8], count: Int, start: Int,
               recovery: Bool = False, snapshot: Bool = False) raises -> Int:
    """Decode into an unpublished edit. The caller cancels on any error."""
    comptime assert TILE_SIDE == 64
    if count < 0 or not 0 <= start <= len(data):
        raise Error("Invalid pixel span range")
    var values = List[UInt32](length=TILE_SIDE,fill=0)
    var seen = Dict[Int,Bool]()
    var cursor = start
    for _ in range(count):
        if cursor+TILE_HEADER > len(data):
            raise Error("Missing pixel tile")
        var tx = Int(_unsigned(data,cursor,2))
        var ty = Int(_unsigned(data,cursor+2,2))
        var runs = Int(_unsigned(data,cursor+4,2))
        var spans = recovery and (runs & _ROW_SPANS) != 0
        if spans:
            runs &= ~_ROW_SPANS
        var tall = False
        cursor += TILE_HEADER
        var key = tx+ty*(MAX_SIDE//TILE_SIDE)
        if not plane.contains(tx*TILE_SIDE,ty*TILE_SIDE) or key in seen:
            raise Error("Invalid or repeated pixel tile")
        seen[key] = True
        if recovery and snapshot and not spans and runs == PREDICTED_RGB:
            cursor = restore_rgb(plane,tx*TILE_SIDE,ty*TILE_SIDE,data,cursor)
            continue
        if not 1 <= runs <= SAMPLES:
            raise Error("Invalid pixel run count")
        var end = 0
        for _ in range(runs):
            if cursor+RUN_HEADER > len(data):
                raise Error("Missing pixel span")
            var first = Int(_unsigned(data,cursor,2))
            var code = Int(_unsigned(data,cursor+2,2))
            var n = code & COUNT_MASK
            var height = 1
            if spans:
                height += n >> _HEIGHT_SHIFT
                n &= _WIDTH_MASK
                tall |= height > 1
            var mode = code & MODE_MASK
            cursor += RUN_HEADER
            var size = _span_bytes(mode,n)
            if (first < end or first >= SAMPLES or n == 0 or n > TILE_SIDE-first%TILE_SIDE
                    or height > TILE_SIDE-first//TILE_SIDE
                    or (n == 1 and (mode == SHARED_ALPHA or mode == SHARED_RGB))
                    or cursor+size > len(data)):
                raise Error("Invalid pixel span")
            var x = tx*TILE_SIDE+first%TILE_SIDE
            var y = ty*TILE_SIDE+first//TILE_SIDE
            if mode == REPEATED:
                var color = UInt32(_unsigned(data,cursor,4))
                for i in range(n):
                    values[i] = color
            elif mode == SHARED_ALPHA:
                var alpha = UInt32(data[cursor])
                for i in range(n):
                    values[i] = (UInt32(_unsigned(data,cursor+1+3*i,3)) << 8) | alpha
            elif mode == SHARED_RGB:
                var rgb = UInt32(_unsigned(data,cursor,3)) << 8
                for i in range(n):
                    values[i] = rgb | UInt32(data[cursor+3+i])
            else:
                for i in range(n):
                    values[i] = UInt32(_unsigned(data,cursor+4*i,4))
            for dy in range(height):
                plane.put_run(x,y+dy,values,n,require_changes=True)
            cursor += size
            # No following span may revisit a row covered before the last.
            end = first+(height-1)*TILE_SIDE+n
        if spans and not tall:
            raise Error("Missing repeated pixel row")
    return cursor
