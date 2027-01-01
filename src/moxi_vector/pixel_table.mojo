"""Lossless sRGB layer descriptors shared by recovery and editable SVG.

Layer zero is always a vector layer. Plane indices follow stable layer IDs,
independent of display order. The high bit of each ID stores alpha lock.
"""
from std.collections import Optional
from .effect_recipe import read_recipe, take_recipe, write_recipe, RECIPE_BYTES, MAX_RECIPE_BYTES
from .saved_selections import SELECTION_SLOTS
from moxi.pixel_mask import LayerMask
from .mask_runs import MASK_HEADER, MaskReader, UNIT, header
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE, MAX_SIDE
from .wire import append_unsigned as _put, read_unsigned as _unsigned
from .studio import Studio, PixelOrigin, MAX_LAYERS

comptime SRGB8_V1 = UInt8(1)
comptime WITH_ORIGINS = UInt8(2)
comptime WITH_MASKS = UInt8(3)
comptime WITH_SELECTIONS = UInt8(4)
comptime WITH_EFFECTS = UInt8(5)
# Version 6 puts a bounded run of variable recipes after the fixed plane
# descriptors. Older files retain their original layout byte for byte.
comptime WITH_TONES = UInt8(6)
# Version 7 prefixes each variable recipe with a byte count and UTF-8 name.
# Unnamed documents keep using the earliest sufficient format.
comptime WITH_NAMES = UInt8(7)
comptime MAX_NAME_BYTES = 255
comptime RECIPE_LENGTH = 4
comptime SLOT_BYTES = 8+MASK_HEADER
comptime SELECTION_BYTES = SELECTION_SLOTS*SLOT_BYTES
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


def check_pixel_name(name: String) raises:
    if name.byte_length() > MAX_NAME_BYTES or chr(0xFFFE) in name or chr(0xFFFF) in name:
        raise Error("Invalid or oversized pixel layer name")
    for b in name.as_bytes():
        if b < 32:
            raise Error("Control character in layer name")


def append_table(mut prefix: List[UInt8], studio: Studio) raises:
    if not 1 <= studio.pixel_count < len(studio.layers) <= MAX_LAYERS or studio.is_pixel(0):
        raise Error("The base layer must contain vectors")
    var saved = studio.selections.count > 0
    var adjusted = False
    var named = False
    var extended = False
    var masked = saved
    var moved = False
    for i in range(len(studio.layers)):
        var origin = studio.layers[i].origin
        if not studio.is_pixel(i) and (origin.x or origin.y or studio.layers[i].style.alpha_locked
                                        or studio.layers[i].pixel_name.byte_length()):
            raise Error("Unexpected pixel state on a vector layer")
        moved = moved or origin.x != 0 or origin.y != 0
        if studio.is_pixel(i):
            named = named or studio.layers[i].pixel_name.byte_length() != 0
            if studio.layers[i].plane >= len(studio.planes):
                raise Error("Missing pixel layer")
            masked = masked or studio.planes[studio.layers[i].plane].mask.present()
            adjusted = adjusted or len(studio.planes[studio.layers[i].plane].effects) != 0
            extended = extended or studio.planes[studio.layers[i].plane].effects.needs_variable_recipe()
    var variable = named or extended
    masked = masked or adjusted or named
    var count = 0
    prefix.append(WITH_NAMES if named else WITH_TONES if extended else WITH_EFFECTS if adjusted else WITH_SELECTIONS if saved else
                  WITH_MASKS if masked else WITH_ORIGINS if moved else SRGB8_V1)
    var recipes = List[UInt8]()
    prefix.append(UInt8(studio.pixel_count))
    if variable:
        for i in range(len(studio.layers)):
            if studio.is_pixel(i):
                if named:
                    ref name = studio.layers[i].pixel_name
                    check_pixel_name(name)
                    recipes.append(UInt8(name.byte_length()))
                    for b in name.as_bytes():
                        recipes.append(b)
                write_recipe(recipes,studio.planes[studio.layers[i].plane].effects)
        _put(prefix,UInt64(len(recipes)),RECIPE_LENGTH)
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
            if adjusted and not variable:
                write_recipe(prefix,plane.effects,True)
    if count != studio.pixel_count:
        raise Error("Inconsistent pixel layer count")
    if variable:
        prefix.extend(recipes^)
    if saved or adjusted or named:
        for slot in range(SELECTION_SLOTS):
            var channel = studio.selections.get(slot)
            if channel.active():
                append_selection(prefix,LayerMask(channel))
            else:
                for _ in range(SLOT_BYTES):
                    prefix.append(0)


def append_selection(mut data: List[UInt8], mask: LayerMask) raises:
    if not mask.enabled or not mask.present():
        raise Error("Invalid saved selection")
    ref channel = mask.channel._data.value()[]
    _put(data,UInt64(channel.width),4)
    _put(data,UInt64(channel.height),4)
    header(data,mask)


def read_selection(data: List[UInt8], at: Int, available: Int) raises -> MaskReader:
    if not 0 <= at <= len(data)-SLOT_BYTES:
        raise Error("Truncated selection descriptor")
    var reader = MaskReader(data,at+8,Int(_unsigned(data,at,4)),Int(_unsigned(data,at+4,4)),available)
    if not reader._enabled:
        raise Error("Disabled saved selection")
    return reader^


def header_size(version: UInt8) -> Int:
    return 2+RECIPE_LENGTH if version >= WITH_TONES else 2


def table_size(data: List[UInt8], offset: Int) raises -> Int:
    if not 0 <= offset <= len(data)-2:
        raise Error("Truncated pixel header")
    var version = data[offset]
    var count = Int(data[offset+1])
    if not SRGB8_V1 <= version <= WITH_NAMES or not 1 <= count < MAX_LAYERS:
        raise Error("Invalid pixel layer table")
    var stride = PLANE_BYTES+(ORIGIN_BYTES if version != SRGB8_V1 else 0)
    if version >= WITH_MASKS:
        stride += MASK_HEADER
    if version == WITH_EFFECTS:
        stride += RECIPE_BYTES
    var extra = 0
    if version >= WITH_TONES:
        if len(data)-offset < header_size(version):
            raise Error("Missing tone recipe length")
        extra = Int(_unsigned(data,offset+2,RECIPE_LENGTH))
        var named = version == WITH_NAMES
        var limit = MAX_RECIPE_BYTES+(1+MAX_NAME_BYTES if named else 0)
        if not count*(2 if named else 1) <= extra <= count*limit:
            raise Error("Invalid tone recipe length")
    return header_size(version)+count*stride+extra+(SELECTION_BYTES if version >= WITH_SELECTIONS else 0)


struct MaskQueue(Movable):
    """Decode masks before their source tiles, even in a torn recovery prefix."""
    var readers: List[Optional[MaskReader]]
    var frames: Int

    def __init__(out self):
        self.readers = List[Optional[MaskReader]]()
        self.frames = 0

    def pending(self, layer: Int) -> Bool:
        return Bool(self.readers[layer])

    def read(mut self, mut studio: Studio, layer: Int, data: List[UInt8],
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
            var result = reader.take().finish()
            if layer < len(studio.layers):
                studio.planes[studio.layers[layer].plane].install_mask(result)
            else:
                studio.selections.install(layer-len(studio.layers),result.channel,
                                          studio.pixel_budget-studio.pixel_bytes())


def install_table(mut studio: Studio, data: List[UInt8], offset: Int, mut masks: MaskQueue) raises -> List[Int]:
    """Populate a private, history-free document. Discard on any error."""
    if not 0 <= offset <= len(data)-2 or len(studio.planes) or studio.has_pixels():
        raise Error("Invalid pixel table target or offset")
    var size = table_size(data,offset)
    if size > len(data)-offset:
        raise Error("Truncated pixel layer table")
    var saved = data[offset] >= WITH_SELECTIONS
    var adjusted = False
    if saved:
        size -= SELECTION_BYTES
    var variable = data[offset] >= WITH_TONES
    var named = data[offset] == WITH_NAMES
    var found_name = False
    var found_extended = False
    var first = offset+header_size(data[offset])
    var end = offset+size
    if variable:
        end -= Int(_unsigned(data,offset+2,RECIPE_LENGTH))
    var recipe = end
    var stride = (end-first)//Int(data[offset+1])
    var masked = False
    masks = MaskQueue()
    for _ in range(len(studio.layers)):
        masks.readers.append(Optional[MaskReader]())
    var counts = List[Int](length=len(studio.layers),fill=0)
    var previous = 0
    var available = studio.pixel_budget
    for i in range(first,end,stride):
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
        if data[offset] == WITH_MASKS or saved:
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
        if data[offset] >= WITH_EFFECTS:
            if named:
                if recipe >= offset+size:
                    raise Error("Missing pixel layer name")
                var length = Int(data[recipe])
                recipe += 1
                if recipe+length >= offset+size:
                    raise Error("Truncated pixel layer name or recipe")
                var name = String(from_utf8=data[recipe:recipe+length])
                check_pixel_name(name)
                studio.layers[id].pixel_name = name^
                found_name = found_name or length > 0
                recipe += length
            var effects = (take_recipe(data,recipe) if variable else
                           read_recipe(data,i+PLANE_BYTES+ORIGIN_BYTES+MASK_HEADER,True))
            if recipe > offset+size:
                raise Error("Truncated layer effects")
            found_extended = found_extended or effects.needs_variable_recipe()
            available -= effects.payload_bytes()
            if available < 0:
                raise Error("Layer effects exceed pixel budget")
            adjusted = adjusted or len(effects) != 0
            plane.install_effects(effects)
        studio.planes.append(plane^)
        studio.pixel_count += 1
    if variable and (recipe != offset+size or not (found_name if named else found_extended)):
        raise Error("Invalid variable pixel layer table")
    if data[offset] == WITH_EFFECTS and not adjusted:
        raise Error("Redundant layer effect table")
    if data[offset] == WITH_MASKS and not masked:
        raise Error("Redundant mask table")
    if saved:
        # Coverage frames follow the last image. Slots use directory indices
        # after the real layers but are never added to the drawing order.
        var populated = False
        for slot in range(SELECTION_SLOTS):
            counts.append(0)
            var at = offset+size+slot*SLOT_BYTES
            if not data[at+8]:
                if _unsigned(data,at,8) or _unsigned(data,at+8,MASK_HEADER):
                    raise Error("Invalid empty saved selection")
                masks.readers.append(Optional[MaskReader]())
                continue
            var reader = read_selection(data,at,available)
            populated = True
            available -= reader._units*UNIT
            masks.frames += reader._remaining
            if reader.pending():
                masks.readers.append(Optional(reader^))
            else:
                masks.readers.append(Optional[MaskReader]())
                var result = reader^.finish()
                studio.selections.install(slot,result.channel,0)
        if not populated and not adjusted and not found_name:
            raise Error("Redundant selection table")
    return counts^
