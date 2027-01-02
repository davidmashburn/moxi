"""Lossless vertical prediction for full opaque 64 by 64 recovery tiles.

Each group of 16 pixels has a little-endian word with R, G and B bit
widths in bits 8..11, 4..7 and 0..3. Bit 12 subtracts the green difference
from red and blue. Each channel follows as two little-endian groups of
eight signed differences, first sample in the low bits. The initial row
predicts black. Prediction and reconstruction wrap modulo 256.
"""
from std.bit import count_leading_zeros
from moxi.pixel_tiles import PixelPlane, TILE_SIDE
from .wire import append_unsigned, read_unsigned


comptime _GREEN = 1 << 12
comptime _GROUP = 16
comptime _Samples = SIMD[DType.uint8,_GROUP]
comptime MIN_RGB_BYTES = 2*TILE_SIDE*TILE_SIDE//_GROUP
comptime MAX_RGB_BYTES = MIN_RGB_BYTES+3*TILE_SIDE*TILE_SIDE


def _fold(difference: _Samples) -> _Samples:
    return (difference << 1) ^ (_Samples(0)-(difference >> 7))


def _width(bits: _Samples) -> Int:
    return 32-Int(count_leading_zeros(UInt32(bits.reduce_or())))


def _write(mut data: List[UInt8], values: _Samples, width: Int):
    if not width:
        return
    comptime for start in range(0,_GROUP,8):
        var word: UInt64 = 0
        comptime for i in range(8):
            word |= UInt64(values[start+i]) << UInt64(i*width)
        append_unsigned(data,word,width)


def _read(data: List[UInt8], mut cursor: Int, width: Int) -> _Samples:
    var values = _Samples(0)
    if not width:
        return values
    var mask = UInt64((1 << width)-1)
    comptime for start in range(0,_GROUP,8):
        var word = read_unsigned(data,cursor,width)
        cursor += width
        comptime for i in range(8):
            values[start+i] = UInt8((word >> UInt64(i*width)) & mask)
    return (values >> 1) ^ (_Samples(0)-(values & 1))


def predict_rgb(plane: PixelPlane, key: Int, mut scratch: List[UInt8], limit: Int) raises -> Bool:
    """Replace scratch with a tile payload on success. Discard it on failure."""
    comptime assert TILE_SIDE == 64
    scratch.clear()
    var box = plane.stored_bounds(key)
    if (box.right-box.x != TILE_SIDE or box.bottom-box.y != TILE_SIDE
            or limit < MIN_RGB_BYTES):
        return False
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    var above = List[UInt32](length=TILE_SIDE,fill=0)
    for y in range(TILE_SIDE):
        _ = plane.stored_row(key,y,row)
        for x in range(0,TILE_SIDE,_GROUP):
            # Both buffers hold exactly one complete row. Each load covers
            # one aligned group of indices, including the final 48..63.
            var color = row.unsafe_ptr().unsafe_load[width=_GROUP](x)
            if color.cast[DType.uint8]().reduce_and() != 255:
                return False
            var previous = above.unsafe_ptr().unsafe_load[width=_GROUP](x)
            var dr = ((color >> 24)-(previous >> 24)).cast[DType.uint8]()
            var dg = ((color >> 16)-(previous >> 16)).cast[DType.uint8]()
            var db = ((color >> 8)-(previous >> 8)).cast[DType.uint8]()
            var red = _fold(dr)
            var green = _fold(dg)
            var blue = _fold(db)
            var rg = _fold(dr-dg)
            var bg = _fold(db-dg)
            var r = _width(red)
            var g = _width(green)
            var b = _width(blue)
            var u = _width(rg)
            var v = _width(bg)
            var relative = u+v < r+b
            if relative:
                r = u
                b = v
            if len(scratch)+2*(1+r+g+b) > limit:
                return False
            append_unsigned(scratch,UInt64((_GREEN if relative else 0) | (r << 8) | (g << 4) | b),2)
            if relative:
                _write(scratch,rg,r)
                _write(scratch,green,g)
                _write(scratch,bg,b)
            else:
                _write(scratch,red,r)
                _write(scratch,green,g)
                _write(scratch,blue,b)
        swap(row,above)
    return True


def restore_rgb(mut plane: PixelPlane, x: Int, y: Int, data: List[UInt8], start: Int) raises -> Int:
    """Append one tile to a private edit. Its owner must cancel on failure."""
    if (x < 0 or y < 0 or x%TILE_SIDE or y%TILE_SIDE or x > plane.width-TILE_SIDE
            or y > plane.height-TILE_SIDE or not 0 <= start <= len(data)-MIN_RGB_BYTES):
        raise Error("Invalid predicted tile extent")
    var cursor = start
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    for j in range(TILE_SIDE):
        for first in range(0,TILE_SIDE,_GROUP):
            if cursor > len(data)-2:
                raise Error("Missing predicted group")
            var code = Int(read_unsigned(data,cursor,2))
            cursor += 2
            var r = (code >> 8) & 15
            var g = (code >> 4) & 15
            var b = code & 15
            if code >= 2*_GREEN or max(r,max(g,b)) > 8 or 2*(r+g+b) > len(data)-cursor:
                raise Error("Invalid predicted group")
            var red = _read(data,cursor,r)
            var green = _read(data,cursor,g)
            var blue = _read(data,cursor,b)
            if code & _GREEN:
                red += green
                blue += green
            # Reuse the previous decoded row. Mask by narrowing each lane
            # before widening, so carries never enter another channel.
            var color = row.unsafe_ptr().unsafe_load[width=_GROUP](first)
            red += (color >> 24).cast[DType.uint8]()
            green += (color >> 16).cast[DType.uint8]()
            blue += (color >> 8).cast[DType.uint8]()
            var output = ((red.cast[DType.uint32]() << 24) | (green.cast[DType.uint32]() << 16)
                          | (blue.cast[DType.uint32]() << 8) | 255)
            row.unsafe_ptr().unsafe_store[width=_GROUP](first,output)
        plane.put_run(x,y+j,row,TILE_SIDE,require_changes=True)
    return cursor
