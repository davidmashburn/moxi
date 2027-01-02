"""Lossless vertical prediction for full opaque 64 by 64 recovery tiles.

Each group of 16 pixels has a little-endian word with R, G and B bit
widths in bits 8..11, 4..7 and 0..3. Bit 12 subtracts the green difference
from red and blue. Each channel follows as two little-endian groups of
eight signed differences, first sample in the low bits. The initial row
predicts black. Prediction and reconstruction wrap modulo 256.
"""
from std.bit import count_leading_zeros
from std.utils import StaticTuple
from moxi.pixel_tiles import PixelPlane, TILE_SIDE
from .wire import append_unsigned, read_unsigned


comptime _GREEN = 1 << 12
comptime _GROUP = 16
comptime _Samples = StaticTuple[Int,_GROUP]
comptime MIN_RGB_BYTES = 2*TILE_SIDE*TILE_SIDE//_GROUP
comptime MAX_RGB_BYTES = MIN_RGB_BYTES+3*TILE_SIDE*TILE_SIDE


def _fold(difference: Int) -> Int:
    var byte = difference & 255
    return byte*2 if byte < 128 else 511-byte*2


def _width(bits: Int) -> Int:
    return 32-Int(count_leading_zeros(UInt32(bits)))


def _write(mut data: List[UInt8], values: _Samples, width: Int):
    if not width:
        return
    for start in range(0,_GROUP,8):
        var word: UInt64 = 0
        for i in range(8):
            word |= UInt64(values[start+i]) << UInt64(i*width)
        append_unsigned(data,word,width)


def _read(data: List[UInt8], mut cursor: Int, mut values: _Samples, width: Int):
    var mask = (1 << width)-1
    for start in range(0,_GROUP,8):
        var word = read_unsigned(data,cursor,width)
        cursor += width
        for i in range(8):
            var v = Int(word & UInt64(mask))
            values[start+i] = (v >> 1) ^ -(v & 1)
            word >>= UInt64(width)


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
    var red = _Samples(0)
    var green = _Samples(0)
    var blue = _Samples(0)
    var rg = _Samples(0)
    var bg = _Samples(0)
    for y in range(TILE_SIDE):
        _ = plane.stored_row(key,y,row)
        for x in range(0,TILE_SIDE,_GROUP):
            var r = 0
            var g = 0
            var b = 0
            var u = 0
            var v = 0
            for i in range(_GROUP):
                var color = Int(row[x+i])
                if (color & 255) != 255:
                    return False
                var previous = Int(above[x+i])
                var dr = (color >> 24)-(previous >> 24)
                var dg = (color >> 16)-(previous >> 16)
                var db = (color >> 8)-(previous >> 8)
                red[i] = _fold(dr)
                green[i] = _fold(dg)
                blue[i] = _fold(db)
                rg[i] = _fold(dr-dg)
                bg[i] = _fold(db-dg)
                r |= red[i]
                g |= green[i]
                b |= blue[i]
                u |= rg[i]
                v |= bg[i]
            r = _width(r)
            g = _width(g)
            b = _width(b)
            u = _width(u)
            v = _width(v)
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
    var red = _Samples(0)
    var green = _Samples(0)
    var blue = _Samples(0)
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
            _read(data,cursor,red,r)
            _read(data,cursor,green,g)
            _read(data,cursor,blue,b)
            for i in range(_GROUP):
                var color = Int(row[first+i])
                var adjust = green[i] if code & _GREEN else 0
                var rr = ((color >> 24)+red[i]+adjust) & 255
                var gg = ((color >> 16)+green[i]) & 255
                var bb = ((color >> 8)+blue[i]+adjust) & 255
                row[first+i] = UInt32((rr << 24) | (gg << 16) | (bb << 8) | 255)
        plane.put_run(x,y+j,row,TILE_SIDE,require_changes=True)
    return cursor
