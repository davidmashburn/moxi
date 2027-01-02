"""Sparse straight sRGB RGBA8 planes. Coordinates start at the top left."""
from .pixel_tone import OFF, BLUR, SHARPEN, PixelTone, luma4
from .pixel_kernel import ColorSum, FOCUS_RADIUS, weighted, filter_color
from .pixel_lasso import MaskRow, MASK_SPAN
from .pixel_flow import NO_BUILDUP, deposit
from .pixel_mask_paint import MaskDelta, MaskInk
from .pixel_channel import ChannelRef
from .pixel_histogram import PixelHistogram
from .pixel_effects import LayerEffects, RGBTable
from .pixel_mask import LayerMask
from .pixel_marquee import PixelMarquee
from std.math import ceil
from std.utils import StaticTuple
from std.memory import ArcPointer, OwnedPointer, bitcast
from std.bit import count_trailing_zeros, pop_count
from std.collections import Dict, List


comptime TILE_SIDE = 64
comptime TILE_BYTES = TILE_SIDE * TILE_SIDE * 4
comptime MAX_SIDE = 1 << 20
comptime _STRIDE = MAX_SIDE // TILE_SIDE


def _address(x: Int, y: Int) -> Tuple[Int, Int]:
    var key = (y // TILE_SIDE) * _STRIDE + x // TILE_SIDE
    return key, ((y % TILE_SIDE) * TILE_SIDE + x % TILE_SIDE) * 4


def _erased(dest: UInt32, coverage: UInt8) -> UInt32:
    var alpha = ((dest & 255)*(255-UInt32(coverage))+127)//255
    return (dest & 0xFFFFFF00) | alpha


def _sample(data: List[UInt8], offset: Int) -> UInt32:
    return ((UInt32(data[offset]) << 24) | (UInt32(data[offset+1]) << 16)
            | (UInt32(data[offset+2]) << 8) | UInt32(data[offset+3]))


def _store(mut dest: List[UInt8], offset: Int, rgba: UInt32):
    dest[offset] = UInt8(rgba >> 24)
    dest[offset+1] = UInt8((rgba >> 16) & 255)
    dest[offset+2] = UInt8((rgba >> 8) & 255)
    dest[offset+3] = UInt8(rgba & 255)


@always_inline
def _rgba4(raw: SIMD[DType.uint8,16]) -> SIMD[DType.uint32,4]:
    """Consecutive RGBA bytes to numeric colors, independent of byte order."""
    var samples = SIMD[DType.uint32,4](0)
    comptime for k in range(4):
        samples[k] = ((UInt32(raw[k*4]) << 24) | (UInt32(raw[k*4+1]) << 16)
                      | (UInt32(raw[k*4+2]) << 8) | UInt32(raw[k*4+3]))
    return samples


def _read_colors(data: List[UInt8], offset: Int, n: Int, mut colors: List[UInt32]):
    assert 0 <= n <= len(colors) and 0 <= offset <= len(data)-4*n
    for i in range(0,n-3,4):
        var raw = data.unsafe_ptr().unsafe_load[width=16](offset+4*i)
        colors.unsafe_ptr().unsafe_store[width=4](i,_rgba4(raw))
    for i in range(n-n%4,n):
        colors[i] = _sample(data,offset+4*i)


def _write_colors(mut data: List[UInt8], offset: Int, n: Int, colors: List[UInt32]):
    assert 0 <= n <= len(colors) and 0 <= offset <= len(data)-4*n
    for i in range(0,n-3,4):
        var values = colors.unsafe_ptr().unsafe_load[width=4](i)
        var raw = SIMD[DType.uint8,16](0)
        comptime for k in range(4):
            comptime for c in range(4):
                raw[k*4+c] = UInt8((values[k] >> UInt32(24-8*c)) & 255)
        data.unsafe_ptr().unsafe_store[width=16](offset+4*i,raw)
    for i in range(n-n%4,n):
        _store(data,offset+4*i,colors[i])


@fieldwise_init
struct _Change(Movable):
    var key: Int
    var rows: UInt64
    var data: List[UInt8]


# Only the preview owns mutable bytes. Committed versions are immutable,
# including those parked in history or retained by a duplicated layer.
comptime _Tile = ArcPointer[List[UInt8]]


# Limit both pen-up work and the number of tiles reconstructed on undo.
# Longer strokes can still pack sparse changes or a uniform RGB operation.
comptime _COMPACT_TILES = 64
comptime _SPARSE_TILES = 256
comptime _SPARSE_PIXELS = 4*TILE_SIDE
comptime _DELTA_LIMIT = TILE_BYTES//4


# Dense changes keep one byte per pixel for each affected component,
# plus its shift in a host word. These deltas never leave the process.
# If only one component varies and the others have a fixed difference
# (e.g. one ink color at varying pressure), keep the fixed word once
# and mark where it applies. Length identifies each layout.
comptime _COMPONENT_BYTES = TILE_SIDE*TILE_SIDE+1
comptime _MASK_START = _COMPONENT_BYTES+4
comptime _MASKED_BYTES = _MASK_START+TILE_SIDE*TILE_SIDE//8


def _components[pack: Bool, count: Int, masked: Bool = False](
    mut dest: List[UInt8], source: List[UInt8], other: List[UInt8], components: UInt32 = 0
):
    comptime assert _DELTA_LIMIT < _COMPONENT_BYTES < _MASKED_BYTES < 2*_COMPONENT_BYTES
    comptime assert 1 <= count <= 3 and 3*_COMPONENT_BYTES < TILE_BYTES
    comptime assert not masked or count == 1
    comptime size = _MASKED_BYTES if masked else count*_COMPONENT_BYTES
    assert len(source) == TILE_BYTES
    comptime if pack:
        assert len(other) == TILE_BYTES and len(dest) == size
    else:
        assert len(other) == size and len(dest) == TILE_BYTES
    var shifts = StaticTuple[UInt32,count](0)
    var remaining = components
    comptime for k in range(count):
        comptime if pack:
            assert remaining != 0
            shifts[k] = UInt32(count_trailing_zeros(remaining)) & 24
            remaining &= ~(UInt32(255) << shifts[k])
            dest[k*_COMPONENT_BYTES] = UInt8(shifts[k])
        else:
            shifts[k] = UInt32(other[k*_COMPONENT_BYTES])
            assert shifts[k] <= 24 and shifts[k]%8 == 0
    assert remaining == 0
    var fixed = UInt32(0)
    comptime if masked and not pack:
        fixed = _sample(other,_COMPONENT_BYTES)
    # Keep the four-pixel mask path. For color planes, read adjacent
    # channel differences together, then rebuild complete RGBA groups.
    comptime lanes = 4 if masked else 8
    comptime assert TILE_BYTES % (4*lanes) == 0
    for i in range(0,TILE_BYTES,4*lanes):
        var words = bitcast[DType.uint32,lanes](source.unsafe_ptr().unsafe_load[width=4*lanes](i))
        var index = 1+i//4
        comptime if pack:
            var next = bitcast[DType.uint32,lanes](other.unsafe_ptr().unsafe_load[width=4*lanes](i))
            var diff = words ^ next
            comptime for k in range(count):
                var values = ((diff >> shifts[k]) & 255).cast[DType.uint8]()
                dest.unsafe_ptr().unsafe_store[width=lanes](index+k*_COMPONENT_BYTES,values)
        else:
            var result = words
            comptime for k in range(count):
                var values = other.unsafe_ptr().unsafe_load[width=lanes](index+k*_COMPONENT_BYTES)
                result ^= values.cast[DType.uint32]() << shifts[k]
            comptime if masked:
                # Each mask byte covers two consecutive groups of four.
                var bits = UInt32(other[_MASK_START+i//32]) >> UInt32((i//4)%8)
                var active = (SIMD[DType.uint32,lanes](1,2,4,8) & bits).ne(0)
                result ^= active.select(SIMD[DType.uint32,lanes](fixed),0)
            dest.unsafe_ptr().unsafe_store[width=4*lanes](i,bitcast[DType.uint8,4*lanes](result))


def _channel_count(components: UInt32) -> Int:
    var count = 0
    comptime for k in range(4):
        count += Int((components & (UInt32(255) << UInt32(k*8))) != 0)
    return count


def _xor(mut dest: List[UInt8], offset: Int, left: Span[UInt8, _], right: Span[UInt8, _]):
    # Only operate on whole unaligned blocks inside all three ranges.
    # Source spans point into immutable tiles or private history data.
    var n = len(left)
    assert n == len(right) and offset >= 0 and offset+n <= len(dest)
    var i = 0
    var limit = min(n,len(right),len(dest)-offset)
    while offset >= 0 and i+16 <= limit:
        var value = left.unsafe_ptr().unsafe_load[width=16](i) ^ right.unsafe_ptr().unsafe_load[width=16](i)
        dest.unsafe_ptr().unsafe_store[width=16](offset+i,value)
        i += 16
    while i < n:
        dest[offset+i] = left[i] ^ right[i]
        i += 1


# The high bit of the in-memory row number identifies a bitmap instead
# of a span. At four runs, nine header bytes beat four three-byte headers.
# Six bits address a row. Bit 6 means one RGBA difference is
# shared by every changed pixel, even when the source colors vary.
comptime _SHARED = 64
comptime _BITMAP = 128
comptime _BITMAP_HEADER = 9


def _scatter[pack: Bool](mut dest: List[UInt8], source: List[UInt8], other: List[UInt8],
                         base: Int, var p: Int, var mask: UInt64) -> Int:
    # A set bit names one four-byte pixel in this row. The packed side
    # has exactly one four-byte slot per set bit, in increasing x order.
    assert 0 <= base <= len(source)-TILE_SIDE*4
    comptime if pack:
        assert len(source) == len(other) and 0 <= p <= len(dest)-4*Int(pop_count(mask))
    else:
        assert len(source) == len(dest) and 0 <= p <= len(other)-4*Int(pop_count(mask))
    while mask:
        var pos = base+4*Int(count_trailing_zeros(mask))
        mask &= mask-1
        var left = source.unsafe_ptr().unsafe_load[width=4](pos)
        var right = other.unsafe_ptr().unsafe_load[width=4](pos if pack else p)
        dest.unsafe_ptr().unsafe_store[width=4](p if pack else pos,left ^ right)
        p += 4
    return p


def _compare_row[against_tile: Bool](new: List[UInt8], old: List[UInt8], row: Int,
                                    mut colors: List[UInt32]) -> Tuple[UInt64,Bool]:
    """Read 64 RGBA samples, tracking changed pixels and scratch-row equality."""
    comptime assert TILE_SIDE == 64
    assert len(colors) == TILE_SIDE and 0 <= row < TILE_SIDE and len(new) == TILE_BYTES
    comptime if against_tile:
        assert len(old) == TILE_BYTES
    var bits = SIMD[DType.uint32,4](0)
    var weights = SIMD[DType.uint32,4](1,2,4,8)
    var difference = SIMD[DType.uint32,4](0)
    var low = UInt64(0)
    comptime for j in range(16):
        var offset = row*TILE_SIDE*4+j*16
        var raw = new.unsafe_ptr().unsafe_load[width=16](offset)
        var changes = raw
        comptime if against_tile:
            changes ^= old.unsafe_ptr().unsafe_load[width=16](offset)
        var changed = bitcast[DType.uint32,4](changes).ne(0)
        bits |= changed.cast[DType.uint32]()*(weights << UInt32(4*(j%8)))
        comptime if j == 7:
            low = UInt64(bits.reduce_add())
            bits = SIMD[DType.uint32,4](0)
        # Compare raw words for coverage, but expose numeric RGBA on all hosts.
        var samples = _rgba4(raw)
        difference |= samples ^ colors.unsafe_ptr().unsafe_load[width=4](4*j)
        colors.unsafe_ptr().unsafe_store[width=4](4*j,samples)
    return low | (UInt64(bits.reduce_add()) << 32), difference.reduce_or() == 0


def _any_bytes[compare: Bool](data: List[UInt8], old: List[UInt8], var rows: UInt64) -> Bool:
    """Any nonzero byte (or difference) in these complete tile rows."""
    comptime assert TILE_SIDE == 64
    assert len(data) == TILE_BYTES
    comptime if compare:
        assert len(old) == TILE_BYTES
    while rows:
        var base = Int(count_trailing_zeros(rows))*TILE_SIDE*4
        rows &= rows-1
        var found = SIMD[DType.uint8,16](0)
        comptime for j in range(16):
            var offset = base+j*16
            var chunk = data.unsafe_ptr().unsafe_load[width=16](offset)
            comptime if compare:
                chunk ^= old.unsafe_ptr().unsafe_load[width=16](offset)
            found |= chunk
        if found.reduce_or():
            return True
    return False


def _changed_pixels(old: List[UInt8], new: List[UInt8], base: Int) -> Tuple[UInt64,UInt32,UInt32]:
    """One bit per RGBA pixel, including invisible colors."""
    comptime assert TILE_SIDE == 64
    assert len(old) == TILE_BYTES and len(new) == TILE_BYTES and 0 <= base <= TILE_BYTES-256
    var weights = SIMD[DType.uint32,4](1,2,4,8)
    var bits = SIMD[DType.uint32,4](0)
    # Each lane collects one pixel out of every four. Only compare whole
    # pixels for equality, so host byte order does not affect the mask.
    var present = SIMD[DType.uint32,4](0)
    var absent = SIMD[DType.uint32,4](0)
    var low = UInt64(0)
    comptime for j in range(16):
        var pos = base+j*16
        var diff = old.unsafe_ptr().unsafe_load[width=16](pos) ^ new.unsafe_ptr().unsafe_load[width=16](pos)
        var words = bitcast[DType.uint32,4](diff)
        var changed = words.ne(0)
        present |= words
        absent |= changed.select(~words,0)
        bits |= changed.cast[DType.uint32]()*(weights << UInt32(4*(j%8)))
        comptime if j == 7:
            low = UInt64(bits.reduce_add())
            bits = SIMD[DType.uint32,4](0)
    # All nonzero words agree exactly when no bit was both set and
    # clear in different words. Unchanged pixels do not participate.
    var mask = low | (UInt64(bits.reduce_add()) << 32)
    return mask, present.reduce_or(), absent.reduce_or()


def _difference(
    old: List[UInt8], new: List[UInt8], rows: UInt64, sparse: Bool
) -> List[UInt8]:
    """Pack changed pixels only. Empty means keep the full version."""
    var masks = StaticTuple[UInt64,TILE_SIDE](0)
    var shared = UInt64(0)
    var components = UInt32(0)
    var missing = UInt32(0)
    var remaining = _SPARSE_PIXELS
    var size = 0
    var pending = rows
    while pending:
        var row = Int(count_trailing_zeros(pending))
        pending &= pending-1
        var mask, used, absent = _changed_pixels(old,new,row*TILE_SIDE*4)
        if sparse:
            # Count actual changes. The live preview may touch extra rows
            # which a journal replay skips entirely.
            remaining -= Int(pop_count(mask))
            if remaining < 0:
                return List[UInt8]()
        var uniform = (used & absent) == 0
        components |= used
        missing |= absent
        masks[row] = mask
        # A header costs three bytes. Even a one-pixel gap costs four.
        var starts = mask & ~(mask << 1)
        if uniform and pop_count(mask) > 1:
            shared |= UInt64(1) << UInt64(row)
            size += 7 if pop_count(starts) == 1 else _BITMAP_HEADER+4
        else:
            size += min(_BITMAP_HEADER,3*Int(pop_count(starts)))+4*Int(pop_count(mask))
        if size > _DELTA_LIMIT:
            # Once two components vary, we need a plane for every
            # nonzero component. Four planes would exceed the full tile.
            var varying = components & missing
            var shift = UInt32(count_trailing_zeros(varying)) & 24
            if (varying >> shift) > 255 and _channel_count(components) == 4:
                return List[UInt8]()
    if size > _DELTA_LIMIT:
        var varying = components & missing
        var shift = UInt32(count_trailing_zeros(varying)) & 24
        if (varying >> shift) > 255:
            var count = _channel_count(components)
            var planes = List[UInt8](length=count*_COMPONENT_BYTES,fill=0)
            if count == 2:
                _components[True,2](planes,old,new,components)
            else:
                _components[True,3](planes,old,new,components)
            return planes^
        var fixed = components & ~(UInt32(255) << shift)
        var packed = List[UInt8](length=_MASKED_BYTES if fixed else _COMPONENT_BYTES,fill=0)
        if fixed:
            _components[True,1,True](packed,old,new,varying)
            _store(packed,_COMPONENT_BYTES,fixed)
            for y in range(TILE_SIDE):
                for j in range(8):
                    packed[_MASK_START+8*y+j] = UInt8((masks[y] >> UInt64(8*j)) & 255)
        else:
            _components[True,1](packed,old,new,varying)
        return packed^
    var data = List[UInt8](length=size,fill=0)
    var p = 0
    pending = rows
    while pending:
        var row = Int(count_trailing_zeros(pending))
        pending &= pending-1
        var mask = masks[row]
        var starts = mask & ~(mask << 1)
        if (shared >> UInt64(row)) & 1:
            var first = Int(count_trailing_zeros(mask))
            if pop_count(starts) == 1:
                data[p] = UInt8(row | _SHARED)
                data[p+1] = UInt8(first)
                data[p+2] = UInt8(first+Int(pop_count(mask)))
                p += 3
            else:
                data[p] = UInt8(row | _SHARED | _BITMAP)
                _store(data,p+1,UInt32(mask >> 32))
                _store(data,p+5,UInt32(mask & 0xFFFFFFFF))
                p += _BITMAP_HEADER
            var pos = (row*TILE_SIDE+first)*4
            _store(data,p,_sample(old,pos) ^ _sample(new,pos))
            p += 4
            continue
        if 3*Int(pop_count(starts)) > _BITMAP_HEADER:
            data[p] = UInt8(row | _BITMAP)
            _store(data,p+1,UInt32(mask >> 32))
            _store(data,p+5,UInt32(mask & 0xFFFFFFFF))
            p = _scatter[True](data,old,new,row*TILE_SIDE*4,p+_BITMAP_HEADER,mask)
            continue
        var ends = mask & ~(mask >> 1)
        while ends:
            var first = Int(count_trailing_zeros(starts))
            var end = 1+Int(count_trailing_zeros(ends))
            ends &= ends-1
            starts &= starts-1
            data[p] = UInt8(row)
            data[p+1] = UInt8(first)
            data[p+2] = UInt8(end)
            p += 3
            var start = (row*TILE_SIDE+first)*4
            var stop = (row*TILE_SIDE+end)*4
            _xor(data,p,old[start:stop],new[start:stop])
            p += stop-start
    assert p == size
    return data^


def _toggle_span(mut dest: List[UInt8], source: List[UInt8], delta: List[UInt8],
                 var first: Int, end: Int, p: Int):
    # A contiguous span needs no per-lane mask. The destination already
    # holds a private copy of all the other pixels in the row.
    assert 0 <= first < end <= len(dest) and len(dest) == len(source)
    assert 0 <= p <= len(delta)-4 and (end-first)%4 == 0
    var bytes = delta.unsafe_ptr().unsafe_load[width=4](p)
    var word = bitcast[DType.uint32,1](bytes)
    var block = bitcast[DType.uint8,16](SIMD[DType.uint32,4](word))
    while first+16 <= end:
        var prior = source.unsafe_ptr().unsafe_load[width=16](first)
        dest.unsafe_ptr().unsafe_store[width=16](first,prior ^ block)
        first += 16
    while first < end:
        var prior = source.unsafe_ptr().unsafe_load[width=4](first)
        dest.unsafe_ptr().unsafe_store[width=4](first,prior ^ bytes)
        first += 4


def _toggle_row(mut dest: List[UInt8], source: List[UInt8], delta: List[UInt8],
                base: Int, p: Int, var mask: UInt64):
    # The same four bytes in every selected lane. Keep them in tile
    # order across the bitcasts, independent of the machine's byte order.
    assert 0 <= base <= len(dest)-256 and len(dest) == len(source) and 0 <= p <= len(delta)-4
    var word = bitcast[DType.uint32,1](delta.unsafe_ptr().unsafe_load[width=4](p))
    var weights = SIMD[DType.uint32,4](1,2,4,8)
    var value = SIMD[DType.uint32,4](word)
    for offset in range(base,base+256,16):
        var active = (weights & UInt32(mask & 15)).ne(0)
        var diff = bitcast[DType.uint8,16](active.select(value,0))
        var prior = source.unsafe_ptr().unsafe_load[width=16](offset)
        dest.unsafe_ptr().unsafe_store[width=16](offset,prior ^ diff)
        mask >>= 4


# Shorter than the smallest row record (three header bytes and a pixel).
# Each visible sample toggles the same RGB bits. Alpha selects the same
# pixels in either direction, including on partially occupied edge tiles.
comptime _RGB_BYTES = 4


def _rgb_block(source: List[UInt8], offset: Int, word: UInt32) -> SIMD[DType.uint8,16]:
    var alpha = bitcast[DType.uint32,1](SIMD[DType.uint8,4](0,0,0,255))
    var data = source.unsafe_ptr().unsafe_load[width=16](offset)
    var pixels = bitcast[DType.uint32,4](data)
    var visible = (pixels & alpha).ne(0)
    return bitcast[DType.uint8,16](pixels ^ visible.select(SIMD[DType.uint32,4](word),0))


def _rgb_difference(old: List[UInt8], new: List[UInt8]) -> List[UInt8]:
    assert len(old) == TILE_BYTES and len(new) == TILE_BYTES
    # Guess from the first visible pixel, then verify every byte. Neither
    # the touched rows nor the command that produced them affect the fit.
    var first = 0
    while first < TILE_BYTES and not old[first+3]:
        first += 4
    if first == TILE_BYTES or old[first+3] != new[first+3]:
        return List[UInt8]()
    var diff = old.unsafe_ptr().unsafe_load[width=4](first) ^ new.unsafe_ptr().unsafe_load[width=4](first)
    var word = bitcast[DType.uint32,1](diff)
    if not word:
        return List[UInt8]()
    for base in range(0,TILE_BYTES,128):
        var mismatch = SIMD[DType.uint8,16](0)
        comptime for i in range(8):
            var offset = base+16*i
            mismatch |= _rgb_block(old,offset,word) ^ new.unsafe_ptr().unsafe_load[width=16](offset)
        if mismatch.reduce_or():
            return List[UInt8]()
    var delta = List[UInt8](length=_RGB_BYTES,fill=0)
    delta.unsafe_ptr().unsafe_store[width=4](0,diff)
    return delta^


def _toggle(source: List[UInt8], delta: List[UInt8]) -> _Tile:
    # A duplicate can still own the source. Only mutate a private copy.
    if len(delta) == _RGB_BYTES:
        assert len(source) == TILE_BYTES
        var word = bitcast[DType.uint32,1](delta.unsafe_ptr().unsafe_load[width=4](0))
        var restored = List[UInt8](length=TILE_BYTES,fill=0)
        for offset in range(0,TILE_BYTES,16):
            restored.unsafe_ptr().unsafe_store[width=16](offset,_rgb_block(source,offset,word))
        return _Tile(restored^)
    var result = source.copy()
    if len(delta) == _MASKED_BYTES:
        _components[False,1,True](result,source,delta)
        return _Tile(result^)
    comptime for count in range(1,4):
        if len(delta) == count*_COMPONENT_BYTES:
            _components[False,count](result,source,delta)
            return _Tile(result^)
    var p = 0
    while p < len(delta):
        var tag = Int(delta[p])
        var base = (tag & (TILE_SIDE-1))*TILE_SIDE*4
        if tag & _BITMAP:
            var mask = (UInt64(_sample(delta,p+1)) << 32) | UInt64(_sample(delta,p+5))
            if tag & _SHARED:
                _toggle_row(result,source,delta,base,p+_BITMAP_HEADER,mask)
                p += _BITMAP_HEADER+4
                continue
            p = _scatter[False](result,source,delta,base,p+_BITMAP_HEADER,mask)
            continue
        var first = base+4*Int(delta[p+1])
        var end = base+4*Int(delta[p+2])
        p += 3
        if tag & _SHARED:
            _toggle_span(result,source,delta,first,end,p)
            p += 4
            continue
        _xor(result,first,source[first:end],delta[p:p+end-first])
        p += end-first
    return _Tile(result^)


@fieldwise_init
struct _Version(Movable):
    var key: Int
    var data: _Tile
    var rows: UInt64

    def compact(self) -> Bool:
        # A whole version is always empty (absent) or exactly TILE_BYTES.
        return 0 < len(self.data[]) < TILE_BYTES


@fieldwise_init
struct TileBounds(ImplicitlyCopyable):
    """Half-open layer coordinates, clipped at the right and bottom edges."""
    var x: Int
    var y: Int
    var right: Int
    var bottom: Int


trait PixelTileSink(Movable, Deinitable):
    """Consume a borrowed, zero-padded TILE_SIDE square synchronously.

    The visible extent of an edge tile can be smaller than the buffer.
    Tiles never overlap. Their order is unspecified.
    """
    def reuse(mut self, bounds: TileBounds) -> Bool:
        """True only if this sink has already emitted the matching projection."""
        return False

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        ...


comptime PROJECTION_CHANGES = 256


struct ProjectionChanges(Movable):
    """A short history of changed tile addresses, independent of host damage.

    Each overview can catch up at its own rate. Readers that fall behind
    the ring must redraw. The identity changes on global invalidation.
    """
    var identity: ArcPointer[UInt8]
    var total: Int
    var keys: List[UInt32]

    def __init__(out self):
        self.identity = ArcPointer(UInt8(0))
        self.total = 0
        self.keys = List[UInt32]()

    def record(mut self, key: Int):
        # 14 bits per coordinate at the maximum layer size.
        if not len(self.keys):
            self.keys = List[UInt32](length=PROJECTION_CHANGES,fill=0)
        self.keys[self.total%PROJECTION_CHANGES] = UInt32(key)
        self.total += 1


struct PixelPlane(Movable):
    """One active gesture. The owning document decides when to undo or redo.

    The payload limit includes the preview, committed tiles and both history
    directions. Directories, list headers and the allocator cost extra. Missing
    tiles are exactly zero, including RGB. Never discard a hidden color.
    """
    var width: Int
    var height: Int
    var mask: LayerMask
    var effects: LayerEffects
    var _limit: Int
    var _edit_limit: Int
    var _buffers: Int
    var _delta_bytes: Int
    var _shared_base: Bool
    var _tiles: Dict[Int, _Tile]
    var _pending: List[_Change]
    var _index: Dict[Int, Int]
    var _coverage: Dict[Int, List[UInt8]]
    var _ink: Optional[MaskInk]
    var _editing: Bool
    var _selection: PixelMarquee
    var _alpha_locked: Bool
    # Only allocate tracking for planes drawn at reduced resolution.
    var _projection: Optional[OwnedPointer[ProjectionChanges]]
    var _tracking: Bool
    var _dirty: Dict[Int,Bool]
    var _last_dirty: Int
    var _history: List[List[_Version]]
    var _cursor: Int

    def __init__(out self, width: Int, height: Int, budget: Int) raises:
        if not (0 < width <= MAX_SIDE and 0 < height <= MAX_SIDE and budget >= 0):
            raise Error("Invalid pixel extent or budget")
        self.width = width
        self.height = height
        self.effects = LayerEffects()
        self.mask = LayerMask()
        self._limit = budget
        self._edit_limit = self._limit
        self._buffers = 0
        self._delta_bytes = 0
        self._shared_base = False
        self._tiles = Dict[Int, _Tile]()
        self._pending = List[_Change]()
        self._index = Dict[Int, Int]()
        self._coverage = Dict[Int, List[UInt8]]()
        self._projection = None
        self._ink = None
        self._tracking = False
        self._dirty = Dict[Int,Bool]()
        self._last_dirty = -1
        self._selection = PixelMarquee.all()
        self._alpha_locked = False
        self._editing = False
        self._history = List[List[_Version]]()
        self._cursor = 0

    def payload_bytes(self) -> Int:
        return (self._buffers*TILE_BYTES + self._delta_bytes + self.effects.payload_bytes()
                + len(self._coverage)*TILE_SIDE*TILE_SIDE + self.mask.payload_bytes()
                + (self._ink.value().payload_bytes() if self._ink else 0))

    def _exchange_paint(mut self, mut delta: MaskDelta):
        assert not self._editing
        delta.exchange(self.mask)
        if delta.count() > PROJECTION_CHANGES:
            self._projection = None
        for i in range(delta.count()):
            var key = delta._entries[i].key
            if self._projection:
                self._projection.value()[].record(key)
            self._changed(key)

    def _exchange_effects(mut self, mut other: LayerEffects):
        assert not self._editing
        self._projection = None
        swap(self.effects,other)
        self._tracking = False
        self._last_dirty = -1
        self._dirty = Dict[Int,Bool]()

    def install_effects(mut self, var effects: LayerEffects) raises:
        if self._editing or self.payload_bytes()-self.effects.payload_bytes()+effects.payload_bytes() > self._limit:
            raise Error("Cannot install layer effects")
        self._exchange_effects(effects)

    def _exchange_mask(mut self, mut other: LayerMask):
        """Owner has validated the mask and charged both sides of history."""
        assert not self._editing and other.fits(self.width,self.height)
        self._projection = None
        swap(self.mask,other)
        self._tracking = False
        self._last_dirty = -1
        self._dirty = Dict[Int,Bool]()

    def install_mask(mut self, var mask: LayerMask) raises:
        if (self._editing or not mask.fits(self.width,self.height)
                or self.payload_bytes()-self.mask.payload_bytes()+mask.payload_bytes() > self._limit):
            raise Error("Invalid or oversized layer mask")
        self._exchange_mask(mask)

    def duplicate(self, available: Int) raises -> Self:
        """Share only current tiles. Charge the full logical size so an
        independent saved copy can reload even without sharing.
        """
        if self._editing or available < len(self._tiles)*TILE_BYTES+self.mask.payload_bytes()+self.effects.payload_bytes():
            raise Error("Cannot duplicate an active or oversized pixel layer")
        var result = Self(self.width,self.height,self._limit)
        result.effects = self.effects
        result.mask = self.mask
        result._buffers = len(self._tiles)
        result._tiles = self._tiles.copy()
        result._shared_base = True
        return result^

    def tile_mask(self, key: Int, selection: PixelMarquee, mut mask: List[UInt8]) raises -> Bool:
        """False skips this tile. An empty mask on success means full coverage."""
        var box = self.stored_bounds(key)
        mask.clear()
        var coverage = selection.uniform(box.x,box.y,box.right,box.bottom)
        if coverage >= 0:
            return coverage == 255
        var any_selected = False
        var values = MaskRow(0)
        var width = box.right-box.x
        for j in range(TILE_SIDE):
            var y = box.y+j
            var level = selection.row(box.x,y,width,values) if y < box.bottom else 0
            for i in range(TILE_SIDE):
                var value = UInt8(0) if i >= width else UInt8(level) if level >= 0 else values[i]
                mask.append(value)
                any_selected |= value != 0
        return any_selected

    def copy_masked_tile(mut self, source: Self, tx: Int, ty: Int,
                         coverage: List[UInt8]) raises -> Bool:
        """Append a disjoint tile to a new plane. Use only committed source
        bytes. An empty coverage array shares the immutable source tile.
        Zero coverage removes even hidden RGB. Otherwise only alpha changes.
        """
        if (self._editing or len(self._history) or self.width != source.width
                or self.height != source.height or not 0 <= tx < _STRIDE
                or not 0 <= ty < _STRIDE or (len(coverage) and len(coverage) != TILE_SIDE*TILE_SIDE)):
            raise Error("Invalid masked pixel copy")
        var key = ty*_STRIDE+tx
        if key not in source._tiles or key in self._tiles:
            raise Error("Missing or repeated source tile")
        self._projection = None
        var fits = self.payload_bytes()+TILE_BYTES <= self._limit
        if not len(coverage):
            if not fits:
                raise Error("Not enough memory to copy selected pixels")
            self._tiles[key] = source._tiles[key].copy()
        else:
            ref before = source._tiles[key][]
            var data = List[UInt8]()
            for i in range(len(coverage)):
                var weight = Int(coverage[i])
                if not weight:
                    continue
                var color = _sample(before,i*4)
                var alpha = (Int(color & 255)*weight+127)//255
                var result = (color & 0xFFFFFF00) | UInt32(alpha)
                if not result:
                    continue
                if not len(data):
                    if not fits:
                        raise Error("Not enough memory to copy selected pixels")
                    data = List[UInt8](length=TILE_BYTES,fill=0)
                _store(data,i*4,result)
            if not len(data):
                return False
            self._tiles[key] = _Tile(data^)
        self._buffers += 1
        return True

    def copy_axis_tile(mut self, source: Self, left: Int, top: Int,
                       swap_axes: Bool, reverse_x: Bool) raises:
        """Build one destination tile for a flip or quarter turn. Reverse
        exactly one output axis. Read each source row or column in runs
        ending at tile boundaries, including clipped document edges.
        """
        if (self._editing or len(self._history) or not self.contains(left,top)
                or left%TILE_SIDE or top%TILE_SIDE
                or self.width != (source.height if swap_axes else source.width)
                or self.height != (source.width if swap_axes else source.height)):
            raise Error("Invalid pixel transform tile")
        self._gather(source,left,top,swap_axes,reverse_x,not reverse_x,0,0)

    def crop_tile(mut self, source: Self, left: Int, top: Int, dx: Int, dy: Int) raises:
        """Retain the source samples at the translated destination coordinates."""
        if (self._editing or len(self._history) or not self.contains(left,top)
                or left%TILE_SIDE or top%TILE_SIDE or dx < 0 or dy < 0
                or dx > source.width-self.width or dy > source.height-self.height):
            raise Error("Invalid crop tile")
        self.frame_tile(source,left,top,dx,dy)

    def frame_tile(mut self, source: Self, left: Int, top: Int, dx: Int, dy: Int) raises:
        """Copy the intersection and leave any newly exposed space transparent."""
        if (self._editing or len(self._history) or not self.contains(left,top)
                or left%TILE_SIDE or top%TILE_SIDE
                or not -MAX_SIDE <= dx <= MAX_SIDE or not -MAX_SIDE <= dy <= MAX_SIDE):
            raise Error("Invalid layer frame tile")
        # An aligned interior tile can share the original immutable bytes.
        # Gather clipped edges separately so padding stays zero.
        if (dx%TILE_SIDE == 0 and dy%TILE_SIDE == 0
                and 0 <= left+dx <= source.width-TILE_SIDE and 0 <= top+dy <= source.height-TILE_SIDE
                and left+TILE_SIDE <= self.width and top+TILE_SIDE <= self.height):
            var src, _ = _address(left+dx,top+dy)
            if src in source._tiles:
                var dest, _ = _address(left,top)
                if dest in self._tiles or self.payload_bytes()+TILE_BYTES > self._limit:
                    raise Error("Repeated or oversized crop tile")
                self._projection = None
                self._tiles[dest] = source._tiles[src].copy()
                self._buffers += 1
            return
        self._gather(source,left,top,False,False,False,dx,dy)

    def _gather(mut self, source: Self, left: Int, top: Int, swap_axes: Bool,
                reverse_x: Bool, reverse_y: Bool, dx: Int, dy: Int) raises:
        var key = (top//TILE_SIDE)*_STRIDE+left//TILE_SIDE
        if key in self._tiles:
            raise Error("Repeated pixel transform tile")
        var data = List[UInt8]()
        var end = min(self.width,left+TILE_SIDE)
        var step = (-4 if reverse_x else 4)*(TILE_SIDE if swap_axes else 1)
        var start = left
        var first_row = top
        var bottom = min(self.height,top+TILE_SIDE)
        if not swap_axes and not reverse_x and not reverse_y:
            # Clip before computing a tile address. An out-of-range column
            # could otherwise alias a tile on the previous or following row.
            start = max(start,-dx)
            end = min(end,source.width-dx)
            first_row = max(first_row,-dy)
            bottom = min(bottom,source.height-dy)
        for y in range(first_row,bottom):
            var v = self.height-1-y if reverse_y else y+dy
            var x = start
            while x < end:
                var u = self.width-1-x if reverse_x else x+dx
                var n = min(end-x,u%TILE_SIDE+1 if reverse_x else TILE_SIDE-u%TILE_SIDE)
                var src, offset = _address(v if swap_axes else u,u if swap_axes else v)
                if src in source._tiles:
                    ref before = source._tiles[src][]
                    var dest = ((y-top)*TILE_SIDE+x-left)*4
                    # Only the first nonzero sample needs an allocation
                    # check. The remaining runs are disjoint byte copies.
                    var first = 0
                    if not len(data):
                        while first < n and not _sample(before,offset+first*step):
                            first += 1
                        if first < n:
                            if self.payload_bytes()+TILE_BYTES > self._limit:
                                raise Error("Not enough memory to transform this layer")
                            data = List[UInt8](length=TILE_BYTES,fill=0)
                    for i in range(first,n):
                        comptime for channel in range(4):
                            data[dest+i*4+channel] = before[offset+i*step+channel]
                x += n
        if len(data):
            self._projection = None
            self._tiles[key] = _Tile(data^)
            self._buffers += 1

    def tile_count(self) -> Int:
        return len(self._tiles)

    def contains(self, x: Int, y: Int) -> Bool:
        return 0 <= x < self.width and 0 <= y < self.height

    def sample(self, x: Int, y: Int, preview: Bool = True) raises -> UInt32:
        if not self.contains(x,y):
            raise Error("Outside pixel layer")
        var key, offset = _address(x,y)
        if preview and self._editing:
            var i = self._index.get(key,-1)
            if i >= 0:
                return _sample(self._pending[i].data,offset)
        if key in self._tiles:
            return _sample(self._tiles[key][],offset)
        return 0

    def begin(mut self, available: Int = -1, alpha_locked: Bool = False,
              selection: PixelMarquee = PixelMarquee.all()) raises:
        """Optionally limit additional allocation to a shared budget."""
        if self._editing:
            raise Error("Finish the current pixel edit first")
        self._edit_limit = self._limit
        if available >= 0:
            self._edit_limit = self.payload_bytes()+min(available,self._limit-self.payload_bytes())
        self._editing = True
        self._selection = selection
        self._alpha_locked = alpha_locked

    def begin_mask(mut self, reveal: Bool) raises:
        if not self._editing or self._ink or len(self._pending) or len(self._coverage):
            raise Error("Start a separate edit for the layer mask")
        self._ink = MaskInk(self.mask,reveal,self._edit_limit-self.payload_bytes())

    def painting_mask(self) -> Bool:
        return Bool(self._ink)

    def seal_mask(mut self) raises -> ChannelRef:
        if not self._ink or len(self._pending):
            raise Error("Expected just a mask stroke")
        return self._ink.value().seal()

    def holds_stroke(self, stroke: ChannelRef) -> Bool:
        return Bool(self._ink) and stroke.active() and self._ink.value().sealed == stroke

    def cancel(mut self):
        if self._ink:
            var ink = self._ink.take()
            if self._tracking:
                var stroke = ink.seal()
                for key in stroke._data.value()[]._tiles.keys():
                    self._changed(key)
        if self._tracking:
            for i in range(len(self._pending)):
                self._changed(self._pending[i].key)
        self._buffers -= len(self._pending)
        self._pending = List[_Change]()
        self._index = Dict[Int, Int]()
        self._coverage = Dict[Int, List[UInt8]]()
        self._editing = False
        self._selection = PixelMarquee.all()

    def _check_alpha(mut self, x: Int, y: Int, rgba: UInt32) raises:
        var old = self.sample(x,y,False)
        if old != rgba and (not (old & 255) or ((old ^ rgba) & 255) != 0):
            self.cancel()
            raise Error("Pixel change violates alpha lock")

    def put(mut self, x: Int, y: Int, rgba: UInt32) raises:
        """Replace a sample. Any failed write aborts the entire gesture."""
        if not self._editing:
            raise Error("Start a pixel edit first")
        if not self.contains(x,y):
            self.cancel()
            raise Error("Outside pixel layer")
        if self._alpha_locked:
            self._check_alpha(x,y,rgba)
        var key, offset = _address(x,y)
        var i = self._index.get(key,-1)
        if i < 0:
            if self.sample(x,y,False) == rgba:
                return
            i = self._allocate(key)
        self._changed(key)
        self._pending[i].rows |= UInt64(1) << UInt64(y % TILE_SIDE)
        ref dest = self._pending[i].data
        _store(dest,offset,rgba)

    def _allocate(mut self, key: Int) raises -> Int:
        if self.payload_bytes()+TILE_BYTES > self._edit_limit:
            self.cancel()
            raise Error("Pixel edit exceeds memory budget")
        var data: List[UInt8]
        if key in self._tiles:
            data = self._tiles[key][].copy()
        else:
            data = List[UInt8](length=TILE_BYTES,fill=0)
        return self._stage_tile(key,0,data^)

    def _stage_tile(mut self, key: Int, rows: UInt64, var data: List[UInt8]) -> Int:
        assert len(data) == TILE_BYTES and key not in self._index
        var i = len(self._pending)
        self._index[key] = i
        self._pending.append(_Change(key,rows,data^))
        self._buffers += 1
        return i

    def count_input(self, key: Int, mut histogram: PixelHistogram) raises:
        """Count a committed tile at full coverage, independent of pending writes."""
        var bounds = self.stored_bounds(key)
        ref data = self._tiles[key][]
        var width = bounds.right-bounds.x
        var height = bounds.bottom-bounds.y
        if width == TILE_SIDE:
            histogram.count_rgba(data,0,width*height)
        else:
            for row in range(height):
                histogram.count_rgba(data,row*TILE_SIDE*4,width)

    def try_rgb_table(mut self, key: Int, table: RGBTable) raises -> Bool:
        """Apply a visible RGB lookup to an untouched tile, or request row painting."""
        if not self.whole_layer_edit(preserves_alpha=True) or key in self._index:
            return False
        ref before = self._tiles[key][]
        # One scratch tile, adopted as the preview only if a sample changed.
        # A hidden or unchanged tile must succeed even at the budget limit.
        var data = before.copy()
        table.apply(data)
        return self._finish_table(key,data^)

    def try_luma_table(mut self, key: Int, ramp: List[UInt32]) raises -> Bool:
        """Map visible pixels of one untouched tile. Ramp alpha is color strength."""
        if not self.whole_layer_edit(preserves_alpha=True) or key in self._index:
            return False
        if len(ramp) != 256:
            raise Error("Expected one color per luma value")
        var data = self._tiles[key][].copy()
        # Always a full RGBA tile, including zero padding at its edges.
        comptime assert TILE_BYTES%16 == 0
        var lut = ramp.unsafe_ptr()
        for offset in range(0,TILE_BYTES,16):
            var raw = data.unsafe_ptr().unsafe_load[width=16](offset)
            var samples = SIMD[DType.uint32,4](0)
            var result = raw
            var indices = luma4(raw)
            # Four bounded indices into the 256-entry ramp. Hidden RGB stays intact.
            comptime for p in range(4):
                if raw[4*p+3]:
                    samples[p] = lut.unsafe_load[width=1](Int(indices[p]))
            var strength = samples & 255
            if (strength[0] & strength[1] & strength[2] & strength[3]) == 255:
                comptime for p in range(4):
                    comptime for c in range(3):
                        result[4*p+c] = UInt8((samples[p] >> UInt32(24-8*c)) & 255)
            else:
                comptime for c in range(3):
                    var before = SIMD[DType.uint32,4](0)
                    comptime for p in range(4):
                        before[p] = UInt32(raw[4*p+c])
                    var after = (samples >> UInt32(24-8*c)) & 255
                    var mixed = (before*(255-strength)+after*strength+127)//255
                    comptime for p in range(4):
                        result[4*p+c] = UInt8(mixed[p])
            data.unsafe_ptr().unsafe_store[width=16](offset,result)
        return self._finish_table(key,data^)

    def _finish_table(mut self, key: Int, var data: List[UInt8]) raises -> Bool:
        if self._tiles[key][] == data:
            return True
        if self.payload_bytes()+TILE_BYTES > self._edit_limit:
            self.cancel()
            raise Error("Pixel edit exceeds memory budget")
        _ = self._stage_tile(key,~UInt64(0),data^)
        self._changed(key)
        return True

    def put_run(mut self, x: Int, y: Int, values: List[UInt32], n: Int,
                require_changes: Bool = False) raises:
        """Write the first n samples within one tile row.

        Strict journal runs must differ from the committed layer at every
        sample. A failed run, like a failed put, cancels the transaction.
        """
        if not self._editing:
            raise Error("Start a pixel edit first")
        if (not self.contains(x,y) or n < 1 or n > len(values)
                or n > TILE_SIDE-x%TILE_SIDE or n > self.width-x):
            self.cancel()
            raise Error("Invalid pixel run")
        if self._alpha_locked:
            for j in range(n):
                self._check_alpha(x+j,y,values[j])
        var key, offset = _address(x,y)
        var i = self._index.get(key,-1)
        if i < 0 or require_changes:
            var changed = 0
            if key in self._tiles:
                ref data = self._tiles[key][]
                for j in range(n):
                    changed += Int(_sample(data,offset+j*4) != values[j])
            else:
                for j in range(n):
                    changed += Int(values[j] != 0)
            if require_changes and changed != n:
                self.cancel()
                raise Error("Unchanged pixel in patch")
            if not changed:
                return
            if i < 0:
                i = self._allocate(key)
        self._changed(key)
        self._pending[i].rows |= UInt64(1) << UInt64(y % TILE_SIDE)
        ref dest = self._pending[i].data
        _write_colors(dest,offset,n,values)

    def may_paint(self, box: TileBounds) -> Bool:
        """Conservatively reject whole tiles outside the paint selection."""
        var s = self._selection
        if not s.active():
            return True
        if s.feather or s.channel.active() or s.lasso.count() or s.count() > 1:
            return s.uniform(box.x,box.y,box.right,box.bottom) != 0
        if s.inverted:
            return (s.ellipse or Float64(box.x) < s.left or Float64(box.right) > s.right
                    or Float64(box.y) < s.top or Float64(box.bottom) > s.bottom)
        return (Float64(box.x) < s.right and Float64(box.right) > s.left
                and Float64(box.y) < s.bottom and Float64(box.bottom) > s.top)

    def paint_coverage(self, x: Int, y: Int) -> UInt8:
        """Selection applies to painting only. Recovery writes final samples."""
        return self._selection.coverage(x,y)

    def paint_span(self, x: Int, y: Int, n: Int, mut values: MaskRow) raises -> Int:
        """Uniform coverage or -1 with the span's weights in values."""
        comptime assert TILE_SIDE == MASK_SPAN
        return self._selection.row(x,y,n,values)

    def _allocate_mask(mut self, key: Int) raises:
        if self.payload_bytes()+TILE_SIDE*TILE_SIDE > self._edit_limit:
            self.cancel()
            raise Error("Brush preview exceeds memory budget")
        self._coverage[key] = List[UInt8](length=TILE_SIDE*TILE_SIDE,fill=0)

    def _focus_columns(self, x: Int, y: Int, mut columns: List[ColorSum],
                       mut scratch: List[UInt32]) raises:
        """Sum five committed rows, clamping at layer edges, never at tile seams."""
        comptime r = FOCUS_RADIUS
        var width = min(TILE_SIDE,self.width-x)
        for i in range(width+2*r):
            columns[i] = ColorSum(0)
        for j in range(y-r,y+r+1):
            var row = min(self.height-1,max(0,j))
            _ = self.row_before_edit(x,row,scratch)
            for i in range(width):
                columns[r+i] += weighted(scratch[i])
            for i in range(r):
                columns[i] += weighted(self.sample(max(0,x-r+i),row,False))
                columns[r+width+i] += weighted(self.sample(min(self.width-1,x+width+i),row,False))

    def _brush_row(mut self, x: Int, y: Int, var bits: UInt64, source: UInt32,
                   erase: Bool, mut weights: List[UInt8], mut colors: List[UInt32],
                   tone: PixelTone, mut columns: List[ColorSum], flow: Int = NO_BUILDUP,
                   inks: List[UInt32] = List[UInt32]()) raises:
        """Apply a clipped brush row, keeping peak coverage unless spraying."""
        if (not self._editing or not self.contains(x,y) or x%TILE_SIDE
                or len(weights) != TILE_SIDE or len(colors) != TILE_SIDE
                or (self.width-x < TILE_SIDE and bits >> UInt64(self.width-x))):
            self.cancel()
            raise Error("Invalid brush row")
        var key, offset = _address(x,y)
        var retouch = tone.kind != OFF
        if ((erase and self._alpha_locked) or (retouch and not tone.exposure)
                or ((erase or retouch) and key not in self._tiles
                    and (tone.kind != BLUR or self._alpha_locked))
                or (not erase and not retouch and not (source & 255))):
            return
        if not bits:
            return
        var selected = MaskRow(0)
        var level = 255
        var first = 0
        var end = min(TILE_SIDE,self.width-x)
        if self._selection.active():
            # Keep narrow tips and the two ends of a wide tip from paying
            # for untouched pixels along either side of this tile.
            while not ((bits >> UInt64(first)) & 1):
                first += 1
            while not ((bits >> UInt64(end-1)) & 1):
                end -= 1
            level = self.paint_span(x+first,y,end-first,selected)
            if not level:
                return
        if self._ink:
            try:
                if self._ink.value().add(self.mask,x,y,bits,UInt8(source & 255),
                                         weights,level,selected,first,end,colors,flow):
                    self._changed(key)
            except error:
                self.cancel()
                raise error^
            return
        if tone.filtering():
            self._focus_columns(x,y,columns,colors)
        # These bits can only be removed from here on. Scratch outside
        # them is stale, even when a previous row used a different tile.
        if key in self._tiles:
            ref data = self._tiles[key][]
            var todo = bits
            while todo:
                var i = Int(count_trailing_zeros(todo))
                todo &= todo-1
                colors[i] = _sample(data,offset+i*4)
        else:
            for i in range(TILE_SIDE):
                colors[i] = 0
        if flow != NO_BUILDUP:
            bits = self._spray(key,offset,bits,weights,flow,level,selected,first,end,colors)
            if bits:
                self._paint_row_once(x,y,bits,source,colors,-1,weights,erase,inks)
            return
        if level < 0 or self._alpha_locked or retouch:
            for i in range(first,end):
                var bit = UInt64(1) << UInt64(i)
                if not (bits & bit):
                    continue
                if level < 0:
                    weights[i] = UInt8((Int(weights[i])*Int(selected[i-first])+127)//255)
                if not weights[i] or (self._alpha_locked and not (colors[i] & 255)):
                    bits &= ~bit
                elif retouch:
                    # Skip unmodified pixels before charging a coverage mask.
                    var original = colors[i]
                    if tone.filtering():
                        comptime side = 2*FOCUS_RADIUS+1
                        var total = ColorSum(0)
                        comptime for j in range(side):
                            total += columns[i+j]
                        var weight = (Int(weights[i])*tone.exposure+50)//100
                        colors[i] = filter_color(original,total,side*side,weight,self._alpha_locked,
                                                 100 if tone.kind == SHARPEN else 0)
                    else:
                        colors[i] = tone.apply(original,weights[i])
                    if colors[i] == original:
                        bits &= ~bit
        if not bits:
            return
        bits = self._strongest(key,offset,bits,weights)
        if bits:
            if retouch:
                self._write_row(key,offset,y,bits,colors)
            else:
                self._paint_row_once(x,y,bits,source,colors,-1,weights,erase,inks)

    def _spray(mut self, key: Int, offset: Int, var bits: UInt64, mut weights: List[UInt8],
               flow: Int, level: Int, selected: MaskRow, first: Int, end: Int,
               colors: List[UInt32]) raises -> UInt64:
        # Reuse the same single byte per covered cell as the regular
        # brush. Blend once against the original so opacity stays bounded.
        var index = offset//4
        if key not in self._coverage:
            # Skip fully locked or clipped rows before allocating a tile.
            var any = False
            for i in range(first,end):
                if ((bits >> UInt64(i)) & 1 and (not self._alpha_locked or (colors[i] & 255))
                        and (level > 0 or selected[i-first]) and Int(weights[i])*flow >= 128):
                    any = True
                    break
            if not any:
                return 0
            self._allocate_mask(key)
        ref coverage = self._coverage[key]
        for i in range(first,end):
            var bit = UInt64(1) << UInt64(i)
            if not (bits & bit):
                continue
            var limit = UInt8(level) if level >= 0 else selected[i-first]
            var previous = coverage[index+i]
            var value = deposit(previous,weights[i],flow,limit)
            if value == previous or (self._alpha_locked and not (colors[i] & 255)):
                bits &= ~bit
                continue
            coverage[index+i] = value
            weights[i] = value
        return bits

    def _strongest(mut self, key: Int, offset: Int, var bits: UInt64, weights: List[UInt8]) raises -> UInt64:
        """Keep the strongest coverage so overlapping dabs do not build up."""
        if key not in self._coverage:
            self._allocate_mask(key)
        ref mask = self._coverage[key]
        var todo = bits
        while todo:
            var i = Int(count_trailing_zeros(todo))
            todo &= todo-1
            var index = offset//4+i
            if weights[i] <= mask[index]:
                bits &= ~(UInt64(1) << UInt64(i))
            else:
                mask[index] = weights[i]
        return bits

    def paint(mut self, x: Int, y: Int, source: UInt32, var coverage: UInt8 = 255,
              erase: Bool = False, once: Bool = False) raises:
        """Source-over in encoded sRGB, or reduce alpha and retain hidden RGB.

        Use once for a fixed source and operation per cell throughout a gesture.
        Blend its maximum coverage over the original, even at a crossing.
        """
        if not self.contains(x,y) or not self._editing:
            self.cancel()
            raise Error("Invalid pixel paint target")
        if self._selection.active():
            coverage = UInt8((Int(coverage)*Int(self.paint_coverage(x,y))+127)//255)
        if not coverage or (not erase and not (source & 255)):
            return
        # Source-atop preserves the destination alpha. Skip invisible
        # samples before charging a coverage mask, including hidden RGB.
        var dest: UInt32 = 0
        if self._alpha_locked:
            dest = self.sample(x,y,not once)
            if erase or not (dest & 255):
                return
        if once:
            var key, offset = _address(x,y)
            if key not in self._coverage:
                if erase and key not in self._tiles:
                    return
                self._allocate_mask(key)
            ref mask = self._coverage[key]
            if mask[offset//4] >= coverage:
                return
            mask[offset//4] = coverage
        if not self._alpha_locked:
            dest = self.sample(x,y,not once)
        if erase:
            self.put(x,y,_erased(dest,coverage))
            return
        var sa = ((source & 255)*UInt32(coverage)+127)//255
        if not sa:
            return
        self.put(x,y,self._over(dest,source,sa))

    def _over(self, dest: UInt32, source: UInt32, sa: UInt32) -> UInt32:
        var da = dest & 255
        var front = sa*(da if self._alpha_locked else 255)
        var back = da*(255-sa)
        var total = front+back
        var result = (total+127)//255
        comptime for channel in range(3):
            var shift = UInt32(8+8*channel)
            var a = (source >> shift) & 255
            var b = (dest >> shift) & 255
            result |= ((a*front+b*back+total//2)//total) << shift
        return result

    def row_before_edit(self, x: Int, y: Int, mut colors: List[UInt32]) raises -> Bool:
        """Read one aligned tile row, returning whether alpha is locked."""
        if (not self._editing or not self.contains(x,y) or x%TILE_SIDE
                or len(colors) != TILE_SIDE):
            raise Error("Invalid layer row")
        return self._read_run(x,y,TILE_SIDE,colors,False)

    def preview_run(self, x: Int, y: Int, n: Int, mut colors: List[UInt32]) raises -> Bool:
        """Read n samples including earlier dabs, returning the alpha lock."""
        if (not self._editing or not self.contains(x,y) or n < 1 or n > len(colors)
                or n > TILE_SIDE-x%TILE_SIDE or n > self.width-x):
            raise Error("Invalid pixel preview run")
        return self._read_run(x,y,n,colors,True)

    def _read_run(self, x: Int, y: Int, n: Int, mut colors: List[UInt32], preview: Bool) raises -> Bool:
        var key, offset = _address(x,y)
        var index = self._index.get(key,-1) if preview else -1
        if index >= 0:
            ref pending = self._pending[index].data
            _read_colors(pending,offset,n,colors)
        elif key in self._tiles:
            ref data = self._tiles[key][]
            _read_colors(data,offset,n,colors)
        else:
            for i in range(n):
                colors[i] = 0
        return self._alpha_locked

    def selection_row(self, x: Int, y: Int, mut weights: List[UInt8]) raises -> Int:
        """Return 0 or 255 for a uniform span, or -1 and per-cell weights."""
        if (not self._editing or not self.contains(x,y) or x%TILE_SIDE
                or len(weights) != TILE_SIDE):
            raise Error("Invalid selection row")
        var right = min(self.width,x+TILE_SIDE)
        var values = MaskRow(0)
        var level = self.paint_span(x,y,right-x,values)
        if level < 0:
            for i in range(right-x):
                weights[i] = values[i]
        return level

    def paint_row_once(mut self, x: Int, y: Int, mask: UInt64, source: UInt32,
                      mut scratch: List[UInt32]) raises:
        """Blend the indicated bits over the original row, once per edit."""
        try:
            var weights = List[UInt8](length=TILE_SIDE,fill=0)
            var level = self.selection_row(x,y,weights)
            _ = self.row_before_edit(x,y,scratch)
            self._paint_row_once(x,y,mask,source,scratch,level,weights)
        except error:
            self.cancel()
            raise error^

    def _paint_row_once(mut self, x: Int, y: Int, mask: UInt64, source: UInt32,
                        mut scratch: List[UInt32], level: Int, weights: List[UInt8],
                        erase: Bool = False, inks: List[UInt32] = List[UInt32]()) raises:
        """Blend over row_before_edit. Pass 255 for full strength or -1
        for per-cell weights, including any selection coverage.
        A stamp can supply RGB for each active bit. Its alpha is already
        in the weights. The brush still supplies the overall opacity.
        """
        comptime assert TILE_SIDE == 64
        if (not self._editing or not self.contains(x,y) or x%TILE_SIDE
                or len(scratch) != TILE_SIDE or len(weights) != TILE_SIDE
                or (len(inks) and (len(inks) != TILE_SIDE or level != -1 or erase))
                or (self.width-x < TILE_SIDE and mask >> UInt64(self.width-x))):
            self.cancel()
            raise Error("Invalid layer paint mask")
        var sa = source & 255
        if not mask or not level or (self._alpha_locked if erase else not sa):
            return
        var key, offset = _address(x,y)
        var selected = mask
        var pending = self._index.get(key,-1) if len(inks) else -1
        if level == 255 and key not in self._tiles:
            if self._alpha_locked or erase:
                return
            for i in range(TILE_SIDE):
                scratch[i] = source
        else:
            var todo = mask
            while todo:
                var i = Int(count_trailing_zeros(todo))
                todo &= todo-1
                var bit = UInt64(1) << UInt64(i)
                var weight = UInt8(255) if level == 255 else weights[i]
                var dest = scratch[i]
                if erase:
                    scratch[i] = _erased(dest,weight)
                else:
                    # A tiny positive weight may round to zero opacity.
                    var alpha = (sa*UInt32(weight)+127)//255
                    if not alpha or (self._alpha_locked and not (dest & 255)):
                        selected &= ~bit
                        continue
                    var ink = (inks[i] | 255) if len(inks) else source
                    scratch[i] = ink if alpha == 255 and not self._alpha_locked else self._over(dest,ink,alpha)
                # A stronger stamp can restore the original color over an
                # earlier, weaker mark. Compare to the visible preview then.
                if pending >= 0:
                    dest = _sample(self._pending[pending].data,offset+i*4)
                if scratch[i] == dest:
                    selected &= ~bit
        if selected:
            self._write_row(key,offset,y,selected,scratch)

    def _write_row(mut self, key: Int, offset: Int, y: Int, selected: UInt64,
                   scratch: List[UInt32]) raises:
        var index = self._index.get(key,-1)
        if index < 0:
            index = self._allocate(key)
        self._changed(key)
        self._pending[index].rows |= UInt64(1) << UInt64(y%TILE_SIDE)
        ref pending = self._pending[index].data
        var todo = selected
        while todo:
            var i = Int(count_trailing_zeros(todo))
            todo &= todo-1
            _store(pending,offset+i*4,scratch[i])

    def _exchange(mut self, mut changes: List[_Version], from_preview: Bool = False,
                  pack: Bool = False, pack_rgb: Bool = False):
        # A compact difference works in either direction. Whole versions
        # move between the two directories without copying any samples.
        if len(changes) > PROJECTION_CHANGES:
            self._projection = None
        var empty = _Tile(List[UInt8]())
        for i in range(len(changes)):
            ref change = changes[i]
            if self._projection:
                self._projection.value()[].record(change.key)
            if not from_preview:
                self._changed(change.key)
            var incoming = self._tiles.pop(change.key,empty.copy())
            if change.compact():
                self._tiles[change.key] = _toggle(incoming[],change.data[])
                continue
            swap(incoming,change.data)
            if len(incoming[]):
                if (pack or pack_rgb) and len(change.data[]):
                    var delta = List[UInt8]()
                    if pack_rgb:
                        delta = _rgb_difference(change.data[],incoming[])
                    if pack and not len(delta):
                        delta = _difference(
                            change.data[],incoming[],change.rows,len(changes) > _COMPACT_TILES
                        )
                    if len(delta):
                        self._buffers -= 1
                        self._delta_bytes += len(delta)
                        change.data = _Tile(delta^)
                self._tiles[change.key] = incoming^

    def discard_redo(mut self):
        while len(self._history) > self._cursor:
            var changes = self._history.pop()
            for j in range(len(changes)):
                if changes[j].compact():
                    self._delta_bytes -= len(changes[j].data[])
                elif len(changes[j].data[]):
                    self._buffers -= 1

    def _collect(mut self, mut changes: List[_Version]) raises:
        # Keep the edit open and its limit unchanged across disjoint
        # batches. Charge retained versions until publication.
        for i in range(len(self._pending)):
            ref change = self._pending[i]
            var present = change.key in self._tiles
            # Preview bytes start as a copy (or zero). Only written rows
            # can differ, even if a later dab restored the original color.
            if present and not _any_bytes[True](change.data,self._tiles[change.key][],change.rows):
                self._buffers -= 1
                continue
            # A cleared stroke can leave color on an untouched row. Look
            # there only if all touched rows are now completely empty.
            if (not _any_bytes[False](change.data,change.data,change.rows)
                    and (not present or not _any_bytes[False](change.data,change.data,~change.rows))):
                change.data = List[UInt8]()
                self._buffers -= 1
                if not present:
                    continue
            var next = List[UInt8]()
            swap(next,change.data)
            changes.append(_Version(change.key,_Tile(next^),change.rows))
        self._pending = List[_Change]()
        self._index = Dict[Int, Int]()
        self._coverage = Dict[Int, List[UInt8]]()

    def _publish(mut self, var changes: List[_Version], from_preview: Bool):
        self.discard_redo()
        # Undo of a duplicate's first edit must restore its shared tiles.
        # Decide on the target so staged replay and live edits agree.
        var pack = self._cursor > 0 and len(changes) <= _SPARSE_TILES
        var rgb = len(changes) > _COMPACT_TILES and (self._cursor > 0 or not self._shared_base)
        self._exchange(changes,from_preview,pack=pack,pack_rgb=rgb)
        self._history.append(changes^)
        self._cursor += 1

    def commit(mut self) raises -> Bool:
        """Publish changed tiles only. No change keeps the redo branch."""
        if self._ink:
            self.cancel()
            raise Error("A mask stroke needs its own history record")
        var changes = List[_Version]()
        self._collect(changes)
        self._editing = False
        self._selection = PixelMarquee.all()
        if not len(changes):
            return False
        self._publish(changes^,True)
        return True

    def can_undo(self) -> Bool:
        return not self._editing and self._cursor > 0

    def can_redo(self) -> Bool:
        return not self._editing and self._cursor < len(self._history)

    def undo(mut self) -> Bool:
        if not self.can_undo():
            return False
        self._cursor -= 1
        var changes = List[_Version]()
        swap(changes,self._history[self._cursor])
        self._exchange(changes)
        swap(changes,self._history[self._cursor])
        return True

    def redo(mut self) -> Bool:
        if not self.can_redo():
            return False
        var changes = List[_Version]()
        swap(changes,self._history[self._cursor])
        self._exchange(changes)
        swap(changes,self._history[self._cursor])
        self._cursor += 1
        return True

    def _bounds(self, key: Int) -> TileBounds:
        var x = (key % _STRIDE) * TILE_SIDE
        var y = (key // _STRIDE) * TILE_SIDE
        return TileBounds(x,y,min(x+TILE_SIDE,self.width),min(y+TILE_SIDE,self.height))

    def tracks_updates(self) -> Bool:
        return self._tracking

    def needs_repaint(self) -> Bool:
        """True until the single retained preview has caught up."""
        return not self._tracking or len(self._dirty) != 0

    def presented(mut self):
        """Acknowledge a successful full draw or update for this viewport."""
        self._tracking = True
        self._last_dirty = -1
        if len(self._dirty):
            self._dirty = Dict[Int,Bool]()

    def _changed(mut self, key: Int):
        # Nothing to track during decode, replay, or before the first draw.
        if not self._tracking or key == self._last_dirty:
            return
        # A long series of edits without a frame must not grow a second
        # unbounded directory. The next presentation can rebuild instead.
        if len(self._dirty) >= min(4096,self._limit//TILE_BYTES) and key not in self._dirty:
            self._tracking = False
            self._dirty = Dict[Int,Bool]()
            return
        self._dirty[key] = True
        self._last_dirty = key

    def _present[S: PixelTileSink](self, mut sink: S, box: TileBounds,
                                   data: List[UInt8], mut scratch: List[UInt8],
                                   effects: LayerEffects, live: Bool = True) raises:
        if sink.reuse(box):
            return
        if live and self._ink:
            self._ink.value().project(self.mask,box.x,box.y,data,scratch)
        elif self.mask.enabled or effects.active():
            self.mask.project_tile(box.x,box.y,data,scratch)
        else:
            sink.tile(box,data)
            return
        effects.project_rgba(scratch)
        sink.tile(box,scratch)

    def visit_updates[S: PixelTileSink](self, mut sink: S, left: Float64, top: Float64,
                                        right: Float64, bottom: Float64) raises -> Bool:
        """Replace whole changed tiles, including clears, in a fixed viewport.

        A false result requires a full redraw onto an empty target. Keep
        damage until presented() so a refused update is safe to retry.
        """
        if not self._tracking:
            return False
        if not (left < right and top < bottom):
            return True
        var scratch = List[UInt8]()
        var blank = List[UInt8]()
        for key in self._dirty.keys():
            var box = self._bounds(key)
            if not (Float64(box.x) < right and Float64(box.y) < bottom
                    and Float64(box.right) > left and Float64(box.bottom) > top):
                continue
            var i = self._index.get(key,-1)
            if i >= 0:
                self._present(sink,box,self._pending[i].data,scratch,self.effects)
            elif key in self._tiles:
                self._present(sink,box,self._tiles[key][],scratch,self.effects)
            else:
                if not len(blank):
                    blank = List[UInt8](length=TILE_BYTES,fill=0)
                sink.tile(box,blank)
        return True

    def visit_tiles[S: PixelTileSink](self, mut sink: S, left: Float64, top: Float64,
                                      right: Float64, bottom: Float64, preview: Bool = True,
                                      draft: Optional[LayerEffects] = None) raises:
        """Visit only the visible portion of the sparse directory.

        Use direct lookups for a small viewport, even on a huge document.
        For zoom-to-fit cap work by resident tiles, including pending additions.
        """
        if not (left < right and top < bottom and right > 0 and bottom > 0
                and left < Float64(self.width) and top < Float64(self.height)):
            return
        var x0 = Int(max(left,0.0))//TILE_SIDE
        var y0 = Int(max(top,0.0))//TILE_SIDE
        var x1 = (Int(ceil(min(right,Float64(self.width))))+TILE_SIDE-1)//TILE_SIDE
        var y1 = (Int(ceil(min(bottom,Float64(self.height))))+TILE_SIDE-1)//TILE_SIDE
        var scratch = List[UInt8]()
        # Drafts replace the stack for one draw. Exports always see committed effects.
        var effects = draft.value() if preview and draft else self.effects
        var live = preview and self._editing
        if (x1-x0)*(y1-y0) <= len(self._tiles)+(len(self._pending) if live else 0):
            for y in range(y0,y1):
                for x in range(x0,x1):
                    var key = y*_STRIDE+x
                    var index = self._index.get(key,-1) if live else -1
                    if index >= 0:
                        self._present(sink,self._bounds(key),self._pending[index].data,scratch,effects,live)
                    elif key in self._tiles:
                        self._present(sink,self._bounds(key),self._tiles[key][],scratch,effects,live)
            return
        for key in self._tiles.keys():
            if (x0 <= key%_STRIDE < x1 and y0 <= key//_STRIDE < y1
                    and not (live and key in self._index)):
                self._present(sink,self._bounds(key),self._tiles[key][],scratch,effects,live)
        if live:
            for i in range(len(self._pending)):
                ref change = self._pending[i]
                if x0 <= change.key%_STRIDE < x1 and y0 <= change.key//_STRIDE < y1:
                    self._present(sink,self._bounds(change.key),change.data,scratch,effects,live)

    def stored_keys(self) -> List[Int]:
        """Opaque addresses valid until the next edit. Never copy tile data."""
        var result = List[Int](capacity=len(self._tiles))
        for key in self._tiles.keys():
            result.append(key)
        return result^

    def stored_bounds(self, key: Int) raises -> TileBounds:
        if key not in self._tiles:
            raise Error("Missing stored tile")
        return self._bounds(key)

    def include_visible(self, key: Int, mut area: TileBounds) raises:
        """Extend a half-open rectangle by all nonzero-alpha samples in one tile."""
        var box = self.stored_bounds(key)
        if (area.x <= box.x and area.y <= box.y
                and area.right >= box.right and area.bottom >= box.bottom):
            return
        ref data = self._tiles[key][]
        if self.mask.enabled:
            var scratch = List[UInt8]()
            self.mask.project_tile(box.x,box.y,data,scratch)
            self._include_alpha(scratch,box,area)
        else:
            self._include_alpha(data,box,area)

    def _include_alpha(self, data: List[UInt8], box: TileBounds, mut area: TileBounds):
        for y in range(box.y,box.bottom):
            var row = (y-box.y)*TILE_SIDE*4+3
            var left = 0
            var end = box.right-box.x
            while left < end and not data[row+left*4]:
                left += 1
            if left == end:
                continue
            while end > left+1 and not data[row+(end-1)*4]:
                end -= 1
            area.x = min(area.x,box.x+left)
            area.y = min(area.y,y)
            area.right = max(area.right,box.x+end)
            area.bottom = max(area.bottom,y+1)

    def committed_span(self, x: Int, y: Int, count: Int, mut colors: List[UInt32]) raises:
        """Gather an arbitrary run across committed tiles, including empty gaps."""
        if not self.contains(x,y) or not 0 < count <= min(len(colors),self.width-x):
            raise Error("Invalid pixel span")
        var i = 0
        while i < count:
            var key, offset = _address(x+i,y)
            var n = min(count-i,TILE_SIDE-(x+i)%TILE_SIDE)
            if key in self._tiles:
                ref data = self._tiles[key][]
                for j in range(n):
                    colors[i+j] = _sample(data,offset+4*j)
            else:
                for j in range(n):
                    colors[i+j] = 0
            i += n

    def stored_row(self, key: Int, row: Int, mut colors: List[UInt32]) raises -> UInt64:
        """Snapshot a row against transparent black, preserving invisible RGB."""
        var mask, _ = self.compare_stored_row(key,row,colors)
        return mask

    def compare_stored_row(self, key: Int, row: Int, mut colors: List[UInt32]) raises -> Tuple[UInt64,Bool]:
        """Also report whether this row matches the previous contents of colors."""
        if not (0 <= row < TILE_SIDE and len(colors) == TILE_SIDE):
            raise Error("Invalid stored row")
        ref tile = self._tiles[key][]
        return _compare_row[False](tile,tile,row,colors)

    def adopt_initial(mut self, budget: Int, shared_base: Bool = False) raises:
        """Transfer a finished, history-free plane into a new budget domain."""
        if self._editing or len(self._history) or self.payload_bytes() > budget:
            raise Error("Cannot adopt unfinished or oversized pixel layer")
        self._limit = budget
        self._edit_limit = budget
        self._shared_base = shared_base

    def install_initial(mut self) raises:
        """Append disjoint, nonempty tiles to a history-free document prefix."""
        if not self._editing or len(self._history) or not len(self._pending):
            self.cancel()
            raise Error("Invalid initial pixel data")
        for i in range(len(self._pending)):
            if self._pending[i].key in self._tiles:
                self.cancel()
                raise Error("Repeated initial pixel tile")
        # The decoder writes only nonzero samples against blank tiles.
        # No old buffers can be retained here since the keys are disjoint.
        if not self.commit():
            raise Error("Empty initial pixel data")
        self._history = List[List[_Version]]()
        self._cursor = 0

    def whole_layer_edit(self, preserves_alpha: Bool = False) -> Bool:
        return (self._editing and not self._selection.active() and not self._ink
                and (preserves_alpha or not self._alpha_locked))

    def pending_count(self) -> Int:
        return len(self._pending)

    def pending_bounds(self, i: Int) raises -> TileBounds:
        if not 0 <= i < len(self._pending):
            raise Error("Invalid preview tile")
        return self._bounds(self._pending[i].key)

    def pending_row(self, i: Int, row: Int, mut colors: List[UInt32]) raises -> UInt64:
        """Return a changed-column bitset and the corresponding preview samples.

        Padding stays zero in both versions, including partial edge tiles.
        Look up the old buffer once per row, never once per pixel.
        """
        var mask, _ = self.compare_pending_row(i,row,colors)
        return mask

    def compare_pending_row(self, i: Int, row: Int, mut colors: List[UInt32]) raises -> Tuple[UInt64,Bool]:
        """Also report whether this row matches the previous contents of colors."""
        comptime assert TILE_SIDE <= 64
        if not (0 <= i < len(self._pending) and 0 <= row < TILE_SIDE and len(colors) == TILE_SIDE):
            raise Error("Invalid preview row")
        ref change = self._pending[i]
        if not (change.rows & (UInt64(1) << UInt64(row))):
            return 0,False
        if change.key in self._tiles:
            return _compare_row[True](change.data,self._tiles[change.key][],row,colors)
        return _compare_row[False](change.data,change.data,row,colors)

    def damage(self, undone: Bool = False) -> List[TileBounds]:
        """Changed tile rectangles immediately after commit, redo or undo."""
        var result = List[TileBounds]()
        var i = self._cursor if undone else self._cursor-1
        if 0 <= i < len(self._history):
            for j in range(len(self._history[i])):
                result.append(self._bounds(self._history[i][j].key))
        return result^


struct PixelTransfer[bake_effects: Bool](Movable):
    """Stage changed mask or effect tiles only. The owner keeps the source stable.

    No preview writes reach the source, so presentation never multiplies
    alpha twice. A white mask can be removed even with no free tile budget.
    """
    var _effects: LayerEffects
    var _mask: LayerMask
    var _keys: List[Int]
    var _cursor: Int
    var _remaining: Int
    var _added: Int
    var _scratch: List[UInt8]
    var _changes: List[_Version]

    def __init__(out self, source: PixelPlane, available: Int) raises:
        if available < 0:
            raise Error("Layer exceeds the pixel budget")
        comptime if Self.bake_effects:
            if not len(source.effects):
                raise Error("No effects to bake")
        else:
            if not source.mask.enabled or not source.mask.present():
                raise Error("Enable a layer mask before applying it")
        self._effects = source.effects
        self._mask = source.mask
        self._keys = List[Int]() if Self.bake_effects and not source.effects.active() else source.stored_keys()
        self._cursor = 0
        self._remaining = available
        self._added = 0
        self._scratch = List[UInt8]()
        self._changes = List[_Version]()

    def advance(mut self, source: PixelPlane, tiles: Int) raises -> Bool:
        if source.mask != self._mask or source.effects != self._effects:
            raise Error("Layer appearance changed")
        for _ in range(tiles):
            if self._cursor == len(self._keys):
                break
            var key = self._keys[self._cursor]
            var box = source.stored_bounds(key)
            ref before = source._tiles[key][]
            comptime if Self.bake_effects:
                # Bake straight samples, including those behind a layer mask.
                # The mask stays editable and never gets multiplied into alpha.
                self._scratch = before.copy()
                self._effects.project_rgba(self._scratch)
            else:
                self._mask.project_tile(box.x,box.y,before,self._scratch)
            if before != self._scratch:
                var blank = True
                for byte in self._scratch:
                    if byte:
                        blank = False
                        break
                var after = List[UInt8]()
                if not blank:
                    if self._remaining < TILE_BYTES:
                        raise Error("Not enough memory to apply this layer edit")
                    self._remaining -= TILE_BYTES
                    self._added += 1
                    swap(after,self._scratch)
                self._changes.append(_Version(key,_Tile(after^),~UInt64(0)))
            self._cursor += 1
        return self._cursor == len(self._keys)

    def publish(deinit self, mut target: PixelPlane, available: Int) raises -> Bool:
        if (target._editing or target.mask != self._mask or target.effects != self._effects
                or self._cursor != len(self._keys)
                or self._added*TILE_BYTES > min(available,target._limit-target.payload_bytes())):
            raise Error("Incomplete or oversized layer transfer")
        if not len(self._changes):
            return False
        target._buffers += self._added
        target._publish(self._changes^,False)
        return True


comptime MaskTransfer = PixelTransfer[False]


struct PixelPatch(Movable):
    """Stage disjoint tile batches against shared, committed samples.

    The owner must serialize edits to the source until publication.
    An error discards the entire patch, including earlier batches.
    """
    var plane: PixelPlane
    var _seen: Dict[Int,Bool]
    var _changes: List[_Version]

    def __init__(out self, source: PixelPlane, available: Int, locked: Bool) raises:
        self.plane = source.duplicate(source.payload_bytes())
        self.plane.begin(available,locked)
        self._seen = Dict[Int,Bool]()
        self._changes = List[_Version]()

    def seal(mut self, count: Int) raises:
        if not self.plane._editing or count <= 0 or self.plane.pending_count() != count:
            raise Error("Incomplete pixel patch batch")
        for i in range(count):
            var key = self.plane._pending[i].key
            if key in self._seen:
                raise Error("Repeated pixel patch tile")
            self._seen[key] = True
        self.plane._collect(self._changes)
        if len(self._changes) != len(self._seen):
            raise Error("Unchanged pixel patch tile")

    def publish(deinit self, mut target: PixelPlane, available: Int, locked: Bool) raises:
        # Clearing a tile retains only the old buffer already charged to
        # the target. Other replacements add one buffer apiece.
        var added = self.plane._buffers-len(self.plane._tiles)
        if (target._editing or not self.plane._editing or self.plane.pending_count()
                or target.width != self.plane.width or target.height != self.plane.height
                or locked != self.plane._alpha_locked or not len(self._changes)
                or added*TILE_BYTES > min(available,target._limit-target.payload_bytes())):
            raise Error("Invalid or oversized pixel patch")
        target._buffers += added
        target._publish(self._changes^,False)
