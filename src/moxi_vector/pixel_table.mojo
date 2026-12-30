"""Lossless sRGB layer descriptors shared by recovery and editable SVG.

Layer zero is always a vector layer. Plane indices follow stable layer IDs,
independent of display order. The high bit of each ID stores alpha lock.
"""
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE, MAX_SIDE
from .archive import _put, _unsigned
from .studio import Studio, PixelOrigin, MAX_LAYERS

comptime SRGB8_V1 = UInt8(1)
comptime WITH_ORIGINS = UInt8(2)
comptime LOCK_ALPHA = UInt8(128)
comptime ORIGIN_BYTES = 8
comptime PLANE_BYTES = 13


def append_origin(mut data: List[UInt8], origin: PixelOrigin) raises:
    if not origin.valid():
        raise Error("Invalid layer origin")
    _put(data,UInt64(origin.x+MAX_SIDE),4)
    _put(data,UInt64(origin.y+MAX_SIDE),4)


def read_origin(data: List[UInt8], start: Int) raises -> PixelOrigin:
    if start < 0 or start > len(data)-ORIGIN_BYTES:
        raise Error("Truncated layer origin")
    var origin = PixelOrigin(Int(_unsigned(data,start,4))-MAX_SIDE,
                             Int(_unsigned(data,start+4,4))-MAX_SIDE)
    if not origin.valid():
        raise Error("Invalid layer origin")
    return origin


def append_table(mut prefix: List[UInt8], studio: Studio) raises:
    if not 1 <= studio.pixel_count < len(studio.layers) <= MAX_LAYERS or studio.is_pixel(0):
        raise Error("The base layer must contain vectors")
    var moved = False
    for i in range(len(studio.layers)):
        var origin = studio.layers[i].origin
        if not studio.is_pixel(i) and (origin.x or origin.y or studio.layers[i].style.alpha_locked):
            raise Error("Unexpected pixel state on a vector layer")
        moved = moved or origin.x != 0 or origin.y != 0
    var count = 0
    prefix.append(WITH_ORIGINS if moved else SRGB8_V1)
    prefix.append(UInt8(studio.pixel_count))
    for i in range(len(studio.layers)):
        if studio.is_pixel(i):
            if (studio.layers[i].plane != count or count >= len(studio.planes)
                    or studio.layers[i].boundary.count() or len(studio.layers[i].slots)):
                raise Error("Invalid pixel layer")
            count += 1
            ref plane = studio.planes[studio.layers[i].plane]
            if plane.mask.present():
                raise Error("Cannot store layer masks in this format")
            prefix.append(UInt8(i) | (LOCK_ALPHA if studio.layers[i].style.alpha_locked else UInt8(0)))
            _put(prefix,UInt64(plane.width),4)
            _put(prefix,UInt64(plane.height),4)
            _put(prefix,UInt64(plane.tile_count()),4)
            if moved:
                append_origin(prefix,studio.layers[i].origin)
    if count != studio.pixel_count:
        raise Error("Inconsistent pixel layer count")


def table_size(version: UInt8, count: Int) raises -> Int:
    if (version != SRGB8_V1 and version != WITH_ORIGINS) or not 1 <= count < MAX_LAYERS:
        raise Error("Invalid pixel layer table")
    return 2+count*(PLANE_BYTES+(ORIGIN_BYTES if version == WITH_ORIGINS else 0))


def install_table(mut studio: Studio, data: List[UInt8], offset: Int) raises -> List[Int]:
    """Populate a private, history-free document. Discard on any error."""
    if not 0 <= offset <= len(data)-2 or len(studio.planes) or studio.has_pixels():
        raise Error("Invalid pixel table target or offset")
    var size = table_size(data[offset],Int(data[offset+1]))
    if size > len(data)-offset:
        raise Error("Truncated pixel layer table")
    var stride = PLANE_BYTES+(ORIGIN_BYTES if data[offset] == WITH_ORIGINS else 0)
    var counts = List[Int](length=len(studio.layers),fill=0)
    var previous = 0
    var available = studio.pixel_budget//TILE_BYTES
    for i in range(offset+2,offset+size,stride):
        var id = Int(data[i] & ~LOCK_ALPHA)
        var w = Int(_unsigned(data,i+1,4))
        var h = Int(_unsigned(data,i+5,4))
        var tiles = Int(_unsigned(data,i+9,4))
        if (not previous < id < len(studio.layers) or studio.layers[id].boundary.count()
                or not 1 <= w <= MAX_SIDE or not 1 <= h <= MAX_SIDE
                or tiles > available or tiles > ((w+TILE_SIDE-1)//TILE_SIDE)*((h+TILE_SIDE-1)//TILE_SIDE)):
            raise Error("Invalid pixel layer descriptor")
        previous = id
        counts[id] = tiles
        available -= tiles
        studio.layers[id].style.alpha_locked = (data[i] & LOCK_ALPHA) != 0
        if data[offset] == WITH_ORIGINS:
            studio.layers[id].origin = read_origin(data,i+PLANE_BYTES)
        studio.layers[id].plane = studio.pixel_count
        studio.planes.append(PixelPlane(w,h,studio.pixel_budget))
        studio.pixel_count += 1
    return counts^
