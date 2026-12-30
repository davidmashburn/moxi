"""Lossless sRGB layer descriptors shared by recovery and editable SVG.

Layer zero is always a vector layer. Plane indices follow stable layer IDs,
independent of display order. The high bit of each ID stores alpha lock.
"""
from std.collections import Optional
from .mask_runs import MASK_HEADER, MaskReader, UNIT, header
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE, MAX_SIDE
from .archive import _put, _unsigned
from .studio import Studio, PixelOrigin, MAX_LAYERS

comptime SRGB8_V1 = UInt8(1)
comptime WITH_ORIGINS = UInt8(2)
comptime WITH_MASKS = UInt8(3)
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
    var masked = False
    var moved = False
    for i in range(len(studio.layers)):
        var origin = studio.layers[i].origin
        if not studio.is_pixel(i) and (origin.x or origin.y or studio.layers[i].style.alpha_locked):
            raise Error("Unexpected pixel state on a vector layer")
        moved = moved or origin.x != 0 or origin.y != 0
        if studio.is_pixel(i):
            if studio.layers[i].plane >= len(studio.planes):
                raise Error("Missing pixel layer")
            masked = masked or studio.planes[studio.layers[i].plane].mask.present()
    var count = 0
    prefix.append(WITH_MASKS if masked else (WITH_ORIGINS if moved else SRGB8_V1))
    prefix.append(UInt8(studio.pixel_count))
    for i in range(len(studio.layers)):
        if studio.is_pixel(i):
            if (studio.layers[i].plane != count or count >= len(studio.planes)
                    or studio.layers[i].boundary.count() or len(studio.layers[i].slots)):
                raise Error("Invalid pixel layer")
            count += 1
            ref plane = studio.planes[studio.layers[i].plane]
            if not plane.mask.fits(plane.width,plane.height):
                raise Error("Invalid layer mask dimensions")
            prefix.append(UInt8(i) | (LOCK_ALPHA if studio.layers[i].style.alpha_locked else UInt8(0)))
            _put(prefix,UInt64(plane.width),4)
            _put(prefix,UInt64(plane.height),4)
            _put(prefix,UInt64(plane.tile_count()),4)
            if moved or masked:
                append_origin(prefix,studio.layers[i].origin)
            if masked:
                if plane.mask.present():
                    header(prefix,plane.mask)
                else:
                    for _ in range(MASK_HEADER):
                        prefix.append(0)
    if count != studio.pixel_count:
        raise Error("Inconsistent pixel layer count")


def table_size(version: UInt8, count: Int) raises -> Int:
    if (version != SRGB8_V1 and version != WITH_ORIGINS and version != WITH_MASKS
            or not 1 <= count < MAX_LAYERS):
        raise Error("Invalid pixel layer table")
    return 2+count*(PLANE_BYTES+(ORIGIN_BYTES if version != SRGB8_V1 else 0)
                    +(MASK_HEADER if version == WITH_MASKS else 0))


struct MaskQueue(Movable):
    """Decode masks before their source tiles, even in a torn recovery prefix."""
    var readers: List[Optional[MaskReader]]
    var frames: Int

    def __init__(out self):
        self.readers = List[Optional[MaskReader]]()
        self.frames = 0

    def pending(self, layer: Int) -> Bool:
        return Bool(self.readers[layer])

    def read(mut self, mut plane: PixelPlane, layer: Int, data: List[UInt8],
             var at: Int, count: Int) raises:
        """Publish only after the whole final block has been validated."""
        if not self.pending(layer) or not 1 <= count <= self.readers[layer].value()._remaining:
            raise Error("Unexpected layer mask block")
        ref reader = self.readers[layer]
        for _ in range(count):
            at = reader.value().read(data,at)
        if at != len(data):
            reader.value()._failed = True
            raise Error("Trailing layer mask bytes")
        if not reader.value().pending():
            plane.install_mask(reader.take().finish())


def install_table(mut studio: Studio, data: List[UInt8], offset: Int, mut masks: MaskQueue) raises -> List[Int]:
    """Populate a private, history-free document. Discard on any error."""
    if not 0 <= offset <= len(data)-2 or len(studio.planes) or studio.has_pixels():
        raise Error("Invalid pixel table target or offset")
    var size = table_size(data[offset],Int(data[offset+1]))
    if size > len(data)-offset:
        raise Error("Truncated pixel layer table")
    var stride = (size-2)//Int(data[offset+1])
    var masked = False
    masks = MaskQueue()
    for _ in range(len(studio.layers)):
        masks.readers.append(Optional[MaskReader]())
    var counts = List[Int](length=len(studio.layers),fill=0)
    var previous = 0
    var available = studio.pixel_budget
    for i in range(offset+2,offset+size,stride):
        var id = Int(data[i] & ~LOCK_ALPHA)
        var w = Int(_unsigned(data,i+1,4))
        var h = Int(_unsigned(data,i+5,4))
        var tiles = Int(_unsigned(data,i+9,4))
        if (not previous < id < len(studio.layers) or studio.layers[id].boundary.count()
                or not 1 <= w <= MAX_SIDE or not 1 <= h <= MAX_SIDE
                or tiles > available//TILE_BYTES or tiles > ((w+TILE_SIDE-1)//TILE_SIDE)*((h+TILE_SIDE-1)//TILE_SIDE)):
            raise Error("Invalid pixel layer descriptor")
        previous = id
        counts[id] = tiles
        available -= tiles*TILE_BYTES
        studio.layers[id].style.alpha_locked = (data[i] & LOCK_ALPHA) != 0
        if data[offset] != SRGB8_V1:
            studio.layers[id].origin = read_origin(data,i+PLANE_BYTES)
        studio.layers[id].plane = studio.pixel_count
        var plane = PixelPlane(w,h,studio.pixel_budget)
        if data[offset] == WITH_MASKS:
            var at = i+PLANE_BYTES+ORIGIN_BYTES
            if data[at]:
                var reader = MaskReader(data,at,w,h,available)
                available -= reader._units*UNIT
                masks.frames += reader._remaining
                if reader.pending():
                    masks.readers[id] = Optional(reader^)
                else:
                    plane.install_mask(reader^.finish())
                masked = True
            elif _unsigned(data,at,MASK_HEADER):
                raise Error("Invalid absent mask header")
        studio.planes.append(plane^)
        studio.pixel_count += 1
    if data[offset] == WITH_MASKS and not masked:
        raise Error("Redundant mask table")
    return counts^
