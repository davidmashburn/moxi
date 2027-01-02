"""Ink recovery records for lossless, straight sRGB RGBA8 pixel edits.

Each changed tile stores sorted non-overlapping spans in row-major order.
Two high bits in the sample count select literal RGBA, a shared alpha,
one repeated color or shared RGB. Older readers reject either shared mode
as an oversized run. All integers use little endian encoding.
Full opaque placement and snapshot tiles may instead use RGB prediction.
Tags cannot be a legacy mark length (a multiple of eight).
"""
from std.collections import List
from moxi.pixel_adjustment import (PixelAdjustment, BLUR, SHARPEN, COLOR_TO_ALPHA, COLORIZE, RGB_LOOKUP,
                                   SHARED_LOOKUP_BYTES, SPLIT_LOOKUP_BYTES, GRADIENT_MAP, MAP_SAMPLES)
from moxi.pixel_neighborhood import SHARPEN_RADIUS, MAX_RADIUS
from moxi.pixel_threshold import ThresholdOptions
from moxi.pixel_color import GRAYSCALE, THRESHOLD, GrayMode
from moxi.pixel_colorize import PixelColorize
from moxi.pixel_color_to_alpha import ColorToAlpha
from moxi.pixel_effects import LayerEffects
from moxi_vector.effect_recipe import read_recipe, write_recipe
from moxi.pixel_channel import ChannelRef
from moxi.pixel_mask_paint import MaskPaint
from moxi.pixel_mask import LayerMask
from moxi_vector.mask_runs import MASK_HEADER, MaskWriter, MaskReader, header
from moxi_vector.pixel_runs import SnapshotWriter, TILE_HEADER, RUN_HEADER, SAMPLES, write_tile, read_tiles, reserve_span, set_field
from moxi_vector.saved_selections import SELECTION_SLOTS
from moxi_vector.pixel_table import SLOT_BYTES, append_selection, read_selection
from moxi_vector.pixel_table import LOCK_ALPHA, SRGB8_V1, ORIGIN_BYTES, append_origin, read_origin
from moxi.pixel_warp import WarpCorners, WarpPoint, CORNER_LIMIT
from moxi.pixel_scale import ScaleAnchor
import moxi.pixel_transform as turns
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, PixelPatch, TileBounds, TILE_SIDE, MAX_SIDE, TILE_BYTES
from moxi_vector.studio import Studio, MAX_LAYERS, PixelOrigin, ApplyMask, BakeEffects
from moxi_vector.wire import append_unsigned as _put, read_unsigned as _unsigned
from ink_wire import MAX_RECORD_BYTES


comptime CREATE = UInt8(85)
comptime PATCH = UInt8(86)
comptime SNAPSHOT = UInt8(89)
comptime PLACE = UInt8(90)
comptime MOVE = UInt8(91)
comptime DUPLICATE = UInt8(92)
comptime COPY_AREA = UInt8(93)
comptime TRANSFORM = UInt8(94)
comptime TRANSFORM_BYTES = 4
comptime COORD_BYTES = 3
comptime BOUNDARY_BYTES = TRANSFORM_BYTES+4*COORD_BYTES
comptime WARP_BYTES = TRANSFORM_BYTES+8*COORD_BYTES
comptime SHEAR_BYTES = TRANSFORM_BYTES+3
comptime SHEAR_BIAS = 1 << 20
comptime ROTATE_BYTES = TRANSFORM_BYTES+2
comptime ANGLE_BIAS = 180
comptime SCALE_BYTES = TRANSFORM_BYTES+8
# Only off-center scaling sets the high bit and appends one anchor byte.
# Legacy readers reject the new length instead of recentering the layer.
comptime PIN_SCALE = 1 << 7
comptime PIN_BYTES = SCALE_BYTES+1
comptime CROP_BYTES = TRANSFORM_BYTES+16
comptime DUPLICATE_BYTES = 3
comptime MOVE_BYTES = 3+ORIGIN_BYTES
comptime PLACE_HEADER = 15
comptime TILES_PER_BLOCK = 8
# The layer id in a mixed prefix and the flags in a style command
# both reserve their high bit. Old readers reject either extension.
comptime CREATE_BYTES = 11
comptime HEADER = 7


# Versioned by tag. RGB, transparent and opaque use the exact integer
# ColorToAlpha.apply transform at full coverage, without a selection.
comptime REMOVE_COLOR_V1 = UInt8(103)
comptime REMOVAL_BYTES = 8
# RGB uses one shared table or blue, green, red tables. Keep an explicit
# count so truncation of a split table cannot become a shared mapping.
comptime RGB_LOOKUP_V1 = UInt8(105)
# Encoded Rec. 709 luma followed by the V1 integer HSL tint ramp.
# Two hue bytes, one saturation byte and one biased lightness byte.
comptime COLORIZE_V1 = UInt8(106)
comptime COLORIZE_BYTES = 7
# Rec. 709 luma, followed by a percentage mix or an inclusive cutoff.
# Mode, amount, upper endpoint and channel. Channel zero is encoded luma.
comptime MONOCHROME_V1 = UInt8(107)
comptime MONOCHROME_BYTES = 7
comptime GRAY_MIX = UInt8(1)
comptime BINARY_RANGE = UInt8(2)
# Rounded encoded luma indexes frozen RGBA samples in increasing order.
# Alpha scales the color blend. Pixel alpha never changes.
comptime GRADIENT_MAP_V1 = UInt8(108)
comptime MAP_PREFIX = 3
comptime MAP_BYTES = MAP_PREFIX+4*MAP_SAMPLES
# Layer, kernel, radius or strength, alpha lock, reserved zero.
# All three use committed, edge-clamped, alpha-weighted samples.
comptime FILTER_V1 = UInt8(109)
comptime FILTER_BYTES = 7
comptime BOX_BLUR = UInt8(1)
comptime GAUSSIAN_BLUR = UInt8(2)
comptime SHARPEN_5X5 = UInt8(3)
comptime SHARPEN_AREA = UInt8(4)
comptime GAUSSIAN_SHARPEN = UInt8(5)
comptime LOOKUP_PREFIX = 4
comptime BAKE = UInt8(100)
comptime EFFECT_CHANGE = UInt8(99)
comptime EFFECT_PREFIX = 3
comptime SELECTION_CHANGE = UInt8(98)
comptime SELECTION_PREFIX = 4
comptime STORE_SELECTION = UInt8(1)
comptime CLEAR_SELECTION = UInt8(2)


comptime MASK_CHANGE = UInt8(97)
comptime MASK_PREFIX = 4
comptime REPLACE_MASK = UInt8(1)
comptime DISCARD_MASK = UInt8(2)
comptime ENABLE_MASK = UInt8(3)
comptime DISABLE_MASK = UInt8(4)
comptime APPLY_MASK = UInt8(5)
comptime HIDE_MASK = UInt8(7)
comptime REVEAL_MASK = UInt8(8)
comptime INVERT_MASK = UInt8(6)


def bake(layer: Int) raises -> List[UInt8]:
    if not 0 < layer < MAX_LAYERS:
        raise Error("Invalid pixel layer index")
    return [BAKE,SRGB8_V1,UInt8(layer)]


def effect_change(layer: Int, effects: LayerEffects) raises -> List[UInt8]:
    if not 0 < layer < MAX_LAYERS:
        raise Error("Invalid pixel layer index")
    var data: List[UInt8] = [EFFECT_CHANGE,SRGB8_V1,UInt8(layer)]
    write_recipe(data,effects)
    return data^


def apply_mask(layer: Int) raises -> List[UInt8]:
    if not 0 < layer < MAX_LAYERS:
        raise Error("Invalid pixel layer index")
    return [MASK_CHANGE,SRGB8_V1,UInt8(layer),APPLY_MASK]


def _write_channel(mut pending: Optional[MaskWriter], mut data: List[UInt8],
                   limit: Int, tiles: Int) raises -> Bool:
    if not pending:
        return True
    ref writer = pending.value()
    for _ in range(tiles):
        if not writer.pending():
            break
        writer.write(data,limit)
    return not writer.pending()


struct SelectionChange(Movable):
    """Keep a page-space slot independent of the active layer throughout replay."""
    var data: List[UInt8]
    var _writer: Optional[MaskWriter]
    var _revision: UInt64
    var _slot: Int
    var _channel: ChannelRef
    var _limit: Int

    def __init__(out self, book: Studio, slot: Int, channel: ChannelRef,
                 limit: Int = MAX_RECORD_BYTES) raises:
        if book.active or not book.has_pixels() or not SELECTION_PREFIX <= limit <= MAX_RECORD_BYTES:
            raise Error("Invalid selection target or record limit")
        book.selections.check(slot,channel,book.pixel_budget-book.pixel_bytes())
        self._revision = book.revision
        self._slot = slot
        self._channel = channel
        self._limit = limit
        self._writer = None
        self.data = [SELECTION_CHANGE,SRGB8_V1,UInt8(slot),CLEAR_SELECTION]
        if channel.active():
            var mask = LayerMask(channel)
            reserve_span(self.data,SLOT_BYTES,limit)
            self.data[3] = STORE_SELECTION
            append_selection(self.data,mask)
            self._writer = Optional(MaskWriter(mask))

    def advance(mut self, tiles: Int) raises -> Bool:
        return _write_channel(self._writer,self.data,self._limit,tiles)

    def publish(deinit self, mut book: Studio) raises -> List[UInt8]:
        if self._writer and self._writer.value().pending():
            raise Error("Incomplete saved selection")
        book.save_selection(self._slot,self._channel,self._revision)
        return self.data^


struct MaskChange(Movable):
    """Encode an immutable replacement in batches before journal admission.

    Discard, toggle and invert records refer to the current layer mask. These remain
    four bytes even when the underlying channel is at its memory limit.
    """
    var data: List[UInt8]
    var _writer: Optional[MaskWriter]
    var _revision: UInt64
    var _mask: LayerMask
    var _layer: Int
    var _limit: Int

    def __init__(out self, book: Studio, layer: Int, mask: LayerMask,
                 limit: Int = MAX_RECORD_BYTES) raises:
        if not book.pixel_editable(layer) or not MASK_PREFIX <= limit <= MAX_RECORD_BYTES:
            raise Error("Invalid layer mask target or record limit")
        ref plane = book.planes[book.layers[layer].plane]
        if not mask.fits(plane.width,plane.height) or mask == plane.mask:
            raise Error("Invalid or unchanged layer mask")
        self._revision = book.revision
        self._mask = mask
        self._layer = layer
        self._limit = limit
        self._writer = None
        self.data = [MASK_CHANGE,SRGB8_V1,UInt8(layer),DISCARD_MASK]
        if mask.present():
            if mask.channel == plane.mask.channel:
                self.data[3] = ENABLE_MASK if mask.enabled else DISABLE_MASK
            elif mask == plane.mask.inverted():
                self.data[3] = INVERT_MASK
            else:
                if mask.payload_bytes() > book.pixel_budget-book.pixel_bytes():
                    raise Error("Not enough memory for this layer mask")
                reserve_span(self.data,MASK_HEADER,limit)
                self.data[3] = REPLACE_MASK
                header(self.data,mask)
                self._writer = Optional(MaskWriter(mask))

    def advance(mut self, tiles: Int) raises -> Bool:
        return _write_channel(self._writer,self.data,self._limit,tiles)

    def publish(deinit self, mut book: Studio) raises -> List[UInt8]:
        if book.revision != self._revision or (self._writer and self._writer.value().pending()):
            raise Error("Stale or incomplete layer mask")
        book.set_mask(self._layer,self._mask)
        return self.data^


def _is_paint(command: UInt8) -> Bool:
    return command == HIDE_MASK or command == REVEAL_MASK


def _brush(book: Studio, layer: Int, stroke: LayerMask, reveal: Bool) raises -> MaskPaint:
    if book.active or not book.pixel_editable(layer) or not stroke.enabled or not stroke.channel.tiles():
        raise Error("Invalid mask stroke or target")
    ref plane = book.planes[book.layers[layer].plane]
    var free = book.pixel_budget-book.pixel_bytes()
    if book.pixel_target < 0:
        free -= stroke.payload_bytes()
    elif book.pixel_target != layer or not plane.holds_stroke(stroke.channel):
        raise Error("Another pixel edit is active")
    return MaskPaint(plane.mask,stroke.channel,reveal,free)


struct PaintChange(Movable):
    """Store the local stroke opacity, independent of future brush settings."""
    var _layer: Int
    var _revision: UInt64
    var _paint: MaskPaint
    var _writer: MaskWriter
    var _limit: Int
    var data: List[UInt8]

    def __init__(out self, book: Studio, layer: Int, stroke: ChannelRef, reveal: Bool,
                 limit: Int = MAX_RECORD_BYTES) raises:
        if not MASK_PREFIX+MASK_HEADER <= limit <= MAX_RECORD_BYTES:
            raise Error("Invalid mask stroke record limit")
        var mask = LayerMask(stroke)
        self._paint = _brush(book,layer,mask,reveal)
        self._writer = MaskWriter(mask)
        self._limit = limit
        self._revision = book.revision
        self._layer = layer
        self.data = [MASK_CHANGE,SRGB8_V1,UInt8(layer),REVEAL_MASK if reveal else HIDE_MASK]
        header(self.data,mask)

    def advance(mut self, tiles: Int) raises -> Bool:
        var remaining = tiles
        while remaining > 0 and self._writer.pending():
            self._writer.write(self.data,self._limit)
            remaining -= 1
        return not self._writer.pending() and self._paint.advance(remaining)

    def publish(deinit self, mut book: Studio) raises -> List[UInt8]:
        if self._writer.pending():
            raise Error("Incomplete mask stroke record")
        if not book.paint_mask(self._layer,self._paint^,self._revision):
            return List[UInt8]()
        return self.data^


def transform(layer: Int, kind: Int) raises -> List[UInt8]:
    if not 0 < layer < MAX_LAYERS or not turns.FLIP_X <= kind <= turns.RIGHT:
        raise Error("Invalid pixel transform")
    return [TRANSFORM,SRGB8_V1,UInt8(layer),UInt8(kind)]


def _corner(data: List[UInt8], index: Int) raises -> WarpPoint:
    var start = TRANSFORM_BYTES+index*2*COORD_BYTES
    var x = Int(_unsigned(data,start,COORD_BYTES))-CORNER_LIMIT
    var y = Int(_unsigned(data,start+COORD_BYTES,COORD_BYTES))-CORNER_LIMIT
    # PixelWarp validates the range and winding before scheduling a tile.
    return WarpPoint(x,y)


def transform(layer: Int, turn: turns.PixelTransform) raises -> List[UInt8]:
    if turn.kind == turns.BOUNDARY:
        # Source-relative offsets use a bias. Sizes remain unsigned so a
        # dimension is never inferred from a possibly clipped endpoint.
        comptime assert MAX_SIDE*2 < 1 << (8*COORD_BYTES)
        if not 0 < layer < MAX_LAYERS or not PixelOrigin(turn.dx,turn.dy).valid():
            raise Error("Invalid layer bounds record")
        var bounds: List[UInt8] = [TRANSFORM,SRGB8_V1,UInt8(layer),UInt8(turn.kind)]
        _put(bounds,UInt64(turn.dx+MAX_SIDE),COORD_BYTES)
        _put(bounds,UInt64(turn.dy+MAX_SIDE),COORD_BYTES)
        _put(bounds,UInt64(turn.result.width),COORD_BYTES)
        _put(bounds,UInt64(turn.result.height),COORD_BYTES)
        return bounds^
    if turns.is_warp(turn.kind):
        comptime assert CORNER_LIMIT*2 < 1 << (8*COORD_BYTES)
        if not 0 < layer < MAX_LAYERS or not turn.warp:
            raise Error("Invalid perspective layer")
        ref corners = turn.warp.value().geometry.corners
        var warped: List[UInt8] = [TRANSFORM,SRGB8_V1,UInt8(layer),UInt8(turn.kind)]
        for i in range(4):
            var p = corners.corner(i)
            _put(warped,UInt64(p.x+CORNER_LIMIT),COORD_BYTES)
            _put(warped,UInt64(p.y+CORNER_LIMIT),COORD_BYTES)
        return warped^
    if turns.is_shear(turn.kind):
        comptime assert MAX_SIDE <= SHEAR_BIAS
        if not 0 < layer < MAX_LAYERS or not -MAX_SIDE <= turn.shear <= MAX_SIDE or not turn.shear:
            raise Error("Invalid layer shear")
        var skewed: List[UInt8] = [TRANSFORM,SRGB8_V1,UInt8(layer),UInt8(turn.kind)]
        _put(skewed,UInt64(turn.shear+SHEAR_BIAS),3)
        return skewed^
    if turn.kind == turns.ROTATE or turn.kind == turns.ROTATE_NEAREST:
        if not 0 < layer < MAX_LAYERS or not 0 < abs(turn.degrees) <= ANGLE_BIAS:
            raise Error("Invalid layer rotation")
        var rotated: List[UInt8] = [TRANSFORM,SRGB8_V1,UInt8(layer),UInt8(turn.kind)]
        _put(rotated,UInt64(turn.degrees+ANGLE_BIAS),2)
        return rotated^
    if turn.kind == turns.SMOOTH or turn.kind == turns.NEAREST:
        if not 0 < layer < MAX_LAYERS:
            raise Error("Invalid scale layer")
        var scaled: List[UInt8] = [TRANSFORM,SRGB8_V1,UInt8(layer),UInt8(turn.kind)]
        _put(scaled,UInt64(turn.result.width),4)
        _put(scaled,UInt64(turn.result.height),4)
        if turn.anchor.index != ScaleAnchor.CENTER:
            if not turn.anchor.valid():
                raise Error("Invalid scale anchor")
            scaled[3] |= UInt8(PIN_SCALE)
            scaled.append(UInt8(turn.anchor.index))
        return scaled^
    if turn.kind != turns.CROP:
        return transform(layer,turn.kind)
    if not 0 < layer < MAX_LAYERS:
        raise Error("Invalid crop layer")
    var data: List[UInt8] = [TRANSFORM,SRGB8_V1,UInt8(layer),UInt8(turns.CROP)]
    _put(data,UInt64(turn.dx),4)
    _put(data,UInt64(turn.dy),4)
    _put(data,UInt64(turn.dx+turn.result.width),4)
    _put(data,UInt64(turn.dy+turn.result.height),4)
    return data^


def finish_turn(mut book: Studio, layer: Int, var turn: turns.PixelTransform) raises:
    var origin = book.layers[layer].origin
    origin.x += turn.dx
    origin.y += turn.dy
    book.replace_pixels(layer,turn^.finish(),origin)


def staged(data: List[UInt8]) -> Bool:
    if not len(data):
        return False
    var tag = data[0]
    # Keep small brush strokes on the direct path. No snapshot needed.
    return (tag == TRANSFORM or tag == PLACE or tag == COPY_AREA or tag == MASK_CHANGE
            or tag == BAKE or tag == REMOVE_COLOR_V1 or tag == RGB_LOOKUP_V1
            or tag == COLORIZE_V1 or tag == MONOCHROME_V1 or tag == GRADIENT_MAP_V1
            or tag == FILTER_V1 or tag == SELECTION_CHANGE
            or (tag == PATCH and len(data) >= HEADER and Int(_unsigned(data,3,4)) > TILES_PER_BLOCK))


def _patch_count(data: List[UInt8], free: Int) raises -> Int:
    if len(data) < HEADER or data[0] != PATCH:
        raise Error("Expected a pixel patch")
    var count = Int(_unsigned(data,3,4))
    if not 1 <= count <= (len(data)-HEADER)//(TILE_HEADER+RUN_HEADER+4) or count > free//TILE_BYTES:
        raise Error("Invalid pixel patch size")
    return count


struct LayerReader(Movable):
    """Decode one journal record without exposing an incomplete layer.

    Own the record until the final tile. Neither advancing nor discarding
    a reader changes the document. The caller holds later edits until publish.
    """
    var _data: List[UInt8]
    var _cursor: Int
    var _remaining: Int
    var _bake: Optional[BakeEffects]
    var _apply: Optional[ApplyMask]
    var _paint: Optional[MaskPaint]
    var _mask: Optional[MaskReader]
    var _adjustment: Optional[PixelAdjustment]
    var _patch: Optional[PixelPatch]
    var _revision: UInt64
    var _turn: Optional[turns.PixelTransform]
    var _plane: Optional[PixelPlane]

    def __init__(out self, book: Studio, var data: List[UInt8]) raises:
        if not 3 <= len(data) <= MAX_RECORD_BYTES or data[1] != SRGB8_V1:
            raise Error("Invalid pixel record")
        var layer = Int(data[2])
        var free = book.pixel_budget-book.pixel_bytes()
        self._paint = None
        self._bake = None
        self._apply = None
        self._mask = None
        self._adjustment = None
        self._patch = None
        self._revision = book.revision
        self._turn = None
        self._plane = None
        self._remaining = 0
        self._cursor = 0
        if data[0] == TRANSFORM:
            if len(data) < TRANSFORM_BYTES or not book.pixel_editable(layer):
                raise Error("Invalid pixel transform record")
            var kind = Int(data[3])
            var pinned = kind == (turns.SMOOTH | PIN_SCALE) or kind == (turns.NEAREST | PIN_SCALE)
            if pinned:
                kind -= PIN_SCALE
            var scaling = kind == turns.SMOOTH or kind == turns.NEAREST
            var rotating = kind == turns.ROTATE or kind == turns.ROTATE_NEAREST
            var shearing = turns.is_shear(kind)
            var warping = turns.is_warp(kind)
            var size = (BOUNDARY_BYTES if kind == turns.BOUNDARY else WARP_BYTES if warping
                        else SHEAR_BYTES if shearing else ROTATE_BYTES if rotating
                        else PIN_BYTES if pinned else SCALE_BYTES if scaling
                        else CROP_BYTES if kind == turns.CROP else TRANSFORM_BYTES)
            if len(data) != size:
                raise Error("Invalid pixel transform size")
            var box = TileBounds(0,0,0,0)
            if kind == turns.BOUNDARY:
                var x = Int(_unsigned(data,TRANSFORM_BYTES,COORD_BYTES))-MAX_SIDE
                var y = Int(_unsigned(data,TRANSFORM_BYTES+COORD_BYTES,COORD_BYTES))-MAX_SIDE
                var w = Int(_unsigned(data,TRANSFORM_BYTES+2*COORD_BYTES,COORD_BYTES))
                var h = Int(_unsigned(data,TRANSFORM_BYTES+3*COORD_BYTES,COORD_BYTES))
                var origin = book.layers[layer].origin
                if not PixelOrigin(origin.x+x,origin.y+y).valid():
                    raise Error("New layer bounds lie too far from the page")
                box = TileBounds(x,y,x+w,y+h)
            if kind == turns.CROP:
                box = TileBounds(Int(_unsigned(data,4,4)),Int(_unsigned(data,8,4)),
                                 Int(_unsigned(data,12,4)),Int(_unsigned(data,16,4)))
            ref source = book.planes[book.layers[layer].plane]
            if warping:
                var frame = WarpCorners(_corner(data,0),_corner(data,1),_corner(data,2),_corner(data,3))
                var op = turns.PixelTransform(source,kind,free,frame=frame)
                var origin = book.layers[layer].origin
                if not PixelOrigin(origin.x+op.dx,origin.y+op.dy).valid():
                    raise Error("Perspective transform moves this layer too far")
                self._turn = op^
            elif shearing:
                var shear = Int(_unsigned(data,4,3))-SHEAR_BIAS
                self._turn = turns.PixelTransform(source,kind,free,shear=shear)
            elif rotating:
                var degrees = Int(_unsigned(data,4,2))-ANGLE_BIAS
                self._turn = turns.PixelTransform(source,kind,free,degrees=degrees)
            elif scaling:
                var width = Int(_unsigned(data,4,4))
                var height = Int(_unsigned(data,8,4))
                if source.width == width and source.height == height:
                    raise Error("Scale must change the layer size")
                var anchor = ScaleAnchor()
                if pinned:
                    anchor = ScaleAnchor(Int(data[SCALE_BYTES]))
                    if not anchor.valid() or anchor.index == ScaleAnchor.CENTER:
                        raise Error("Invalid scale anchor")
                var origin = book.layers[layer].origin
                if not PixelOrigin(origin.x+anchor.dx(source.width,width),
                                   origin.y+anchor.dy(source.height,height)).valid():
                    raise Error("Scale moves this layer too far")
                var op = turns.PixelTransform(source,kind,free,width=width,height=height)
                if pinned:
                    op.pin(anchor)
                self._turn = op^
            else:
                self._turn = turns.PixelTransform(source,kind,free,box)
            self._cursor = len(data)
        elif data[0] == BAKE:
            if len(data) != EFFECT_PREFIX or book.pixel_target >= 0:
                raise Error("Invalid effects bake record")
            self._cursor = EFFECT_PREFIX
            self._bake = BakeEffects(book,layer)
        elif data[0] == SELECTION_CHANGE:
            if (len(data) < SELECTION_PREFIX or layer >= SELECTION_SLOTS or not book.has_pixels()
                    or book.active or book.pixel_target >= 0):
                raise Error("Invalid saved selection record or slot")
            self._cursor = SELECTION_PREFIX
            if data[3] == STORE_SELECTION:
                self._mask = read_selection(data,self._cursor,free)
                self._cursor += SLOT_BYTES
            elif data[3] != CLEAR_SELECTION or len(data) != SELECTION_PREFIX:
                raise Error("Invalid saved selection command")
        elif data[0] == MASK_CHANGE:
            if (len(data) < MASK_PREFIX or book.active or book.pixel_target >= 0
                    or not book.pixel_editable(layer)):
                raise Error("Invalid mask record or target")
            ref source = book.planes[book.layers[layer].plane]
            var command = data[3]
            self._cursor = MASK_PREFIX
            if command == REPLACE_MASK or _is_paint(command):
                self._mask = MaskReader(data,MASK_PREFIX,source.width,source.height,free)
                self._cursor += MASK_HEADER
            elif command == APPLY_MASK and len(data) == MASK_PREFIX:
                self._apply = ApplyMask(book,layer)
            elif (len(data) != MASK_PREFIX or not source.mask.present()
                    or (command != DISCARD_MASK and command != ENABLE_MASK
                        and command != DISABLE_MASK and command != INVERT_MASK)):
                raise Error("Invalid layer mask command")
        elif data[0] == REMOVE_COLOR_V1:
            if (len(data) != REMOVAL_BYTES or book.active or book.pixel_target >= 0
                    or not book.pixel_editable(layer) or book.layers[layer].style.alpha_locked):
                raise Error("Invalid color removal record or layer")
            var spec = ColorToAlpha(UInt32(_unsigned(data,3,3)) << 8,Int(data[6]),Int(data[7]))
            ref source = book.planes[book.layers[layer].plane]
            self._patch = PixelPatch(source,free,False)
            self._adjustment = PixelAdjustment(self._patch.value().plane,COLOR_TO_ALPHA,0,removal=spec)
        elif data[0] == FILTER_V1:
            if (len(data) != FILTER_BYTES or book.active or book.pixel_target >= 0
                    or not book.pixel_editable(layer) or not data[4]
                    or data[5] != UInt8(book.layers[layer].style.alpha_locked)):
                raise Error("Invalid neighborhood filter or layer")
            var mode = data[3]
            var radius = SHARPEN_RADIUS
            if mode == SHARPEN_AREA or mode == GAUSSIAN_SHARPEN:
                radius = Int(data[6])
                if (mode == SHARPEN_AREA and radius == SHARPEN_RADIUS) or not 1 <= radius <= MAX_RADIUS:
                    raise Error("Invalid sharpen radius record")
            elif data[6] or (mode != BOX_BLUR and mode != GAUSSIAN_BLUR and mode != SHARPEN_5X5):
                raise Error("Invalid neighborhood filter mode")
            var kind = BLUR if mode == BOX_BLUR or mode == GAUSSIAN_BLUR else SHARPEN
            var gaussian = mode == GAUSSIAN_BLUR or mode == GAUSSIAN_SHARPEN
            ref target = book.layers[layer]
            self._patch = PixelPatch(book.planes[target.plane],free,target.style.alpha_locked)
            self._adjustment = PixelAdjustment(self._patch.value().plane,kind,Int(data[4]),
                                               gaussian=gaussian,sharpen_radius=radius)
        elif data[0] == MONOCHROME_V1:
            if (len(data) != MONOCHROME_BYTES or book.active or book.pixel_target >= 0
                    or not book.pixel_editable(layer)
                    or not ((data[3] == GRAY_MIX and data[5] == 0 and GrayMode(Int(data[6])).valid())
                            or data[3] == BINARY_RANGE)):
                raise Error("Invalid monochrome record or layer")
            var kind = GRAYSCALE if data[3] == GRAY_MIX else THRESHOLD
            ref target = book.layers[layer]
            self._patch = PixelPatch(book.planes[target.plane],free,target.style.alpha_locked)
            var options = ThresholdOptions()
            if kind == THRESHOLD:
                options = ThresholdOptions(Int(data[5]),Int(data[6]))
            var gray = GrayMode(Int(data[6])) if kind == GRAYSCALE else GrayMode.LUMA
            self._adjustment = PixelAdjustment(self._patch.value().plane,kind,Int(data[4]),
                                               threshold=options,gray_mode=gray)
        elif data[0] == COLORIZE_V1:
            if (len(data) != COLORIZE_BYTES or book.active or book.pixel_target >= 0
                    or not book.pixel_editable(layer)):
                raise Error("Invalid colorize record or layer")
            var tint = PixelColorize(Int(_unsigned(data,3,2)),Int(data[5]),Int(data[6])-100)
            ref target = book.layers[layer]
            self._patch = PixelPatch(book.planes[target.plane],free,target.style.alpha_locked)
            self._adjustment = PixelAdjustment(self._patch.value().plane,COLORIZE,0,colorize=tint)
        elif data[0] == GRADIENT_MAP_V1:
            if (len(data) != MAP_BYTES or book.active or book.pixel_target >= 0
                    or not book.pixel_editable(layer)):
                raise Error("Invalid gradient map record or layer")
            var samples = List[UInt32](capacity=MAP_SAMPLES)
            for i in range(MAP_SAMPLES):
                samples.append(UInt32(_unsigned(data,MAP_PREFIX+4*i,4)))
            ref target = book.layers[layer]
            self._patch = PixelPatch(book.planes[target.plane],free,target.style.alpha_locked)
            self._adjustment = PixelAdjustment(self._patch.value().plane,GRADIENT_MAP,0,ramp=samples)
        elif data[0] == RGB_LOOKUP_V1:
            var size = len(data)-LOOKUP_PREFIX
            if ((size != SHARED_LOOKUP_BYTES and size != SPLIT_LOOKUP_BYTES)
                    or Int(data[3])*SHARED_LOOKUP_BYTES != size or book.active
                    or book.pixel_target >= 0 or not book.pixel_editable(layer)):
                raise Error("Invalid RGB lookup record or layer")
            var table = List[UInt8](capacity=size)
            for i in range(LOOKUP_PREFIX,len(data)):
                table.append(data[i])
            ref target = book.layers[layer]
            self._patch = PixelPatch(book.planes[target.plane],free,target.style.alpha_locked)
            self._adjustment = PixelAdjustment(self._patch.value().plane,RGB_LOOKUP,0,lookup=table)
        elif data[0] == PATCH:
            if book.active or book.pixel_target >= 0 or not book.pixel_editable(layer):
                raise Error("Invalid pixel patch target")
            self._remaining = _patch_count(data,free)
            self._cursor = HEADER
            ref target = book.layers[layer]
            self._patch = PixelPatch(book.planes[target.plane],free,target.style.alpha_locked)
        elif data[0] == PLACE:
            if len(data) < PLACE_HEADER or layer != len(book.layers) or layer >= MAX_LAYERS:
                raise Error("Invalid image layer")
            self._cursor = PLACE_HEADER
            self._remaining = Int(_unsigned(data,CREATE_BYTES,4))
            if (self._remaining > free//TILE_BYTES
                    or self._remaining > (len(data)-PLACE_HEADER)//(TILE_HEADER+RUN_HEADER+4)):
                raise Error("Invalid image tile count")
            self._plane = PixelPlane(Int(_unsigned(data,3,4)),Int(_unsigned(data,7,4)),free)
        elif data[0] == COPY_AREA:
            if len(data) < HEADER or not book.pixel_editable(layer) or len(book.layers) >= MAX_LAYERS:
                raise Error("Invalid selection copy")
            ref source = book.planes[book.layers[layer].plane]
            free -= source.mask.payload_bytes()+source.effects.payload_bytes()
            self._cursor = HEADER
            self._remaining = Int(_unsigned(data,3,4))
            if (not 1 <= self._remaining <= min(source.tile_count(),free//TILE_BYTES)
                    or self._remaining > (len(data)-HEADER)//TILE_HEADER):
                raise Error("Invalid selection tile count")
            self._plane = PixelPlane(source.width,source.height,free)
        else:
            raise Error("Expected an image or pixel transform")
        self._data = data^

    def advance(mut self, book: Studio) raises -> Bool:
        var layer = Int(self._data[2])
        if self._turn:
            if self._revision != book.revision:
                raise Error("Stale pixel transform")
            return self._turn.value().advance(book.planes[book.layers[layer].plane],TILES_PER_BLOCK)
        if self._bake:
            return self._bake.value().advance(book,TILES_PER_BLOCK)
        if self._apply:
            return self._apply.value().advance(book,TILES_PER_BLOCK)
        if self._paint:
            return self._paint.value().advance(TILES_PER_BLOCK)
        if self._mask:
            ref mask = self._mask.value()
            for _ in range(TILES_PER_BLOCK):
                if not mask.pending():
                    break
                self._cursor = mask.read(self._data,self._cursor)
            if mask.pending():
                return False
            if self._data[0] == MASK_CHANGE and _is_paint(self._data[3]):
                if self._revision != book.revision:
                    raise Error("Stale mask stroke")
                var stroke = self._mask.take().finish()
                self._paint = _brush(book,layer,stroke,self._data[3] == REVEAL_MASK)
                return False
            return True
        if self._adjustment:
            ref patch = self._patch.value()
            var done = self._adjustment.value().advance(patch.plane,TILES_PER_BLOCK)
            var changed = patch.plane.pending_count()
            if changed:
                patch.seal(changed)
            if done:
                self._cursor = len(self._data)
            return done
        var count = min(TILES_PER_BLOCK,self._remaining)
        if count and self._patch:
            ref patch = self._patch.value()
            self._cursor = read_tiles(patch.plane,self._data,count,self._cursor,recovery=True)
            patch.seal(count)
            self._remaining -= count
        elif count:
            ref plane = self._plane.value()
            if self._data[0] == PLACE:
                plane.begin()
                self._cursor = read_tiles(plane,self._data,count,self._cursor,recovery=True,snapshot=True)
                # Also rejects tiles repeated across batch boundaries.
                plane.install_initial()
            else:
                ref source = book.planes[book.layers[layer].plane]
                self._cursor = _read_masks(plane,source,self._data,count,self._cursor)
            self._remaining -= count
        return not self._remaining

    def publish(mut self, mut book: Studio) raises:
        if self._remaining or self._cursor != len(self._data):
            raise Error("Incomplete or trailing pixel data")
        var layer = Int(self._data[2])
        if self._turn:
            if self._revision != book.revision:
                raise Error("Stale pixel transform")
            finish_turn(book,layer,self._turn.take())
        elif self._data[0] == BAKE:
            if not self._bake:
                raise Error("Consumed layer effects transfer")
            self._bake.take().publish(book)
        elif self._data[0] == SELECTION_CHANGE:
            var channel = ChannelRef()
            if self._data[3] == STORE_SELECTION:
                if not self._mask or self._mask.value().pending():
                    raise Error("Incomplete or consumed selection")
                channel = self._mask.take().finish().channel
            book.save_selection(layer,channel,self._revision)
        elif self._data[0] == MASK_CHANGE:
            if self._revision != book.revision:
                raise Error("Stale layer mask command")
            var command = self._data[3]
            if command == REPLACE_MASK:
                if not self._mask or self._mask.value().pending():
                    raise Error("Incomplete or consumed layer mask")
                book.set_mask(layer,self._mask.take().finish())
            elif _is_paint(command):
                if not self._paint or not book.paint_mask(layer,self._paint.take(),self._revision):
                    raise Error("Incomplete or unchanged mask stroke")
            elif command == APPLY_MASK:
                if not self._apply:
                    raise Error("Consumed layer mask transfer")
                self._apply.take().publish(book)
            elif command == INVERT_MASK:
                book.set_mask(layer,book.planes[book.layers[layer].plane].mask.inverted())
            elif command == DISCARD_MASK:
                book.set_mask(layer,LayerMask())
            else:
                var mask = book.planes[book.layers[layer].plane].mask
                mask.enabled = command == ENABLE_MASK
                book.set_mask(layer,mask)
        elif self._patch:
            book.apply_patch(layer,self._patch.take(),self._revision)
        elif self._data[0] == PLACE:
            book.place_pixels(self._plane.take())
        else:
            book.place_pixel_copy(layer,self._plane.take())


def duplicate(layer: Int) raises -> List[UInt8]:
    if not 0 < layer < MAX_LAYERS:
        raise Error("Invalid pixel layer index")
    return [DUPLICATE,SRGB8_V1,UInt8(layer)]


def move(layer: Int, origin: PixelOrigin) raises -> List[UInt8]:
    if not 0 < layer < MAX_LAYERS:
        raise Error("Invalid pixel layer index")
    var data = List[UInt8](capacity=MOVE_BYTES)
    data.append(MOVE)
    data.append(SRGB8_V1)
    data.append(UInt8(layer))
    append_origin(data,origin)
    return data^


def create(layer: Int, width: Int, height: Int) raises -> List[UInt8]:
    if not (0 < layer < MAX_LAYERS and 1 <= width <= MAX_SIDE and 1 <= height <= MAX_SIDE):
        raise Error("Invalid pixel layer dimensions or index")
    var data = List[UInt8](capacity=CREATE_BYTES)
    data.append(CREATE)
    data.append(SRGB8_V1)
    data.append(UInt8(layer))
    _put(data,UInt64(width),4)
    _put(data,UInt64(height),4)
    return data^


struct PatchWriter(Movable):
    """Encode a frozen pixel preview in small batches before journal admission."""
    var _data: List[UInt8]
    var _colors: List[UInt32]
    var _limit: Int
    var _tile_index: Int
    var _changes: Int

    def __init__(out self, book: Studio, limit: Int = MAX_RECORD_BYTES) raises:
        comptime assert TILE_SIDE == 64
        var layer = book.pixel_target
        if not book.pixel_editable(layer) or not HEADER <= limit <= MAX_RECORD_BYTES:
            raise Error("Invalid pixel preview")
        self._limit = limit
        self._data = List[UInt8](capacity=HEADER)
        self._data.append(PATCH)
        self._data.append(SRGB8_V1)
        self._data.append(UInt8(layer))
        _put(self._data,0,4)
        self._changes = 0
        self._tile_index = 0
        self._colors = List[UInt32](length=TILE_SIDE,fill=0)

    def prefer_command(mut self, book: Studio, preview: PixelAdjustment) raises:
        """Only a completed, unselected preview can replay from settings alone."""
        if (len(self._data) != HEADER or self._tile_index or book.pixel_target != Int(self._data[2])):
            raise Error("Expected a fresh pixel writer")
        ref plane = book.planes[book.layers[book.pixel_target].plane]
        if not plane.pending_count():
            return
        if preview.finished_filter(plane):
            comptime assert FILTER_BYTES == HEADER
            self._data[0] = FILTER_V1
            if preview.kind == SHARPEN:
                # Preserve the original bytes for the default 5 × 5 window.
                self._data[3] = SHARPEN_5X5
                if preview.gaussian or preview.sharpen_radius != SHARPEN_RADIUS:
                    self._data[3] = GAUSSIAN_SHARPEN if preview.gaussian else SHARPEN_AREA
                    self._data[6] = UInt8(preview.sharpen_radius)
            else:
                self._data[3] = GAUSSIAN_BLUR if preview.gaussian else BOX_BLUR
            self._data[4] = UInt8(preview.amount)
            self._data[5] = UInt8(book.layers[book.pixel_target].style.alpha_locked)
            self._tile_index = plane.pending_count()
            return
        if preview.finished_monochrome(plane):
            comptime assert MONOCHROME_BYTES == HEADER
            self._data[0] = MONOCHROME_V1
            self._data[3] = GRAY_MIX if preview.kind == GRAYSCALE else BINARY_RANGE
            self._data[4] = UInt8(preview.amount)
            self._data[5] = 0 if preview.kind == GRAYSCALE else UInt8(preview.threshold.upper)
            self._data[6] = UInt8(preview.gray_mode.value if preview.kind == GRAYSCALE else preview.threshold.channel)
            self._tile_index = plane.pending_count()
            return
        var tint = preview.finished_colorize(plane)
        if tint:
            comptime assert COLORIZE_BYTES == HEADER
            self._data[0] = COLORIZE_V1
            set_field(self._data,3,tint.value().hue,2)
            self._data[5] = UInt8(tint.value().saturation)
            self._data[6] = UInt8(tint.value().lightness+100)
            self._tile_index = plane.pending_count()
            return
        var removal = preview.finished_removal(plane)
        if not removal:
            # Even a one-sample change needs a tile header, one span and
            # four color bytes. Keep small edits on the ordinary path.
            var minimum = HEADER+plane.pending_count()*(TILE_HEADER+RUN_HEADER+4)
            if preview.kind == GRADIENT_MAP:
                if MAP_BYTES >= minimum:
                    return
                var samples = preview.finished_map(plane)
                if not len(samples):
                    return
                reserve_span(self._data,MAP_BYTES-HEADER,self._limit)
                self._data[0] = GRADIENT_MAP_V1
                while len(self._data) > MAP_PREFIX:
                    _ = self._data.pop()
                for color in samples:
                    _put(self._data,UInt64(color),4)
                self._tile_index = plane.pending_count()
                return
            var table = preview.finished_lookup(plane)
            if not len(table) or LOOKUP_PREFIX+len(table) >= minimum:
                return
            reserve_span(self._data,LOOKUP_PREFIX+len(table)-HEADER,self._limit)
            self._data[0] = RGB_LOOKUP_V1
            self._data[3] = UInt8(len(table)//SHARED_LOOKUP_BYTES)
            while len(self._data) > LOOKUP_PREFIX:
                _ = self._data.pop()
            self._data.extend(table^)
            self._tile_index = plane.pending_count()
            return
        reserve_span(self._data,REMOVAL_BYTES-HEADER,self._limit)
        var spec = removal.value()
        self._data[0] = REMOVE_COLOR_V1
        set_field(self._data,3,Int(spec.color >> 8) | (spec.transparent << 24),4)
        self._data.append(UInt8(spec.opaque))
        self._tile_index = plane.pending_count()

    def advance(mut self, book: Studio, tiles: Int) raises -> Bool:
        if len(self._data) < HEADER or book.pixel_target != Int(self._data[2]):
            raise Error("Pixel preview changed")
        ref plane = book.planes[book.layers[book.pixel_target].plane]
        if self._data[0] != PATCH and self._tile_index != plane.pending_count():
            raise Error("Adjustment preview changed")
        for _ in range(tiles):
            if self._tile_index == plane.pending_count():
                break
            if write_tile(plane,self._tile_index,self._data,self._colors,self._limit,recovery=True,repeat_rows=True):
                self._changes += 1
            self._tile_index += 1
        return self._tile_index == plane.pending_count()

    def finish(mut self, book: Studio) raises -> List[UInt8]:
        if not self.advance(book,0):
            raise Error("Unfinished pixel preview")
        if self._data[0] == PATCH:
            if not self._changes:
                return List[UInt8]()
            set_field(self._data,3,self._changes,4)
        var result = List[UInt8]()
        swap(result,self._data)
        return result^


def encode(book: Studio, limit: Int = MAX_RECORD_BYTES) raises -> List[UInt8]:
    """Build the journal payload before publishing or clearing any redo."""
    var writer = PatchWriter(book,limit)
    ref plane = book.planes[book.layers[book.pixel_target].plane]
    _ = writer.advance(book,plane.pending_count())
    return writer.finish(book)


def _apply(mut plane: PixelPlane, data: List[UInt8], count: Int) raises:
    if read_tiles(plane,data,count,HEADER,recovery=True,snapshot=data[0] == SNAPSHOT) != len(data):
        raise Error("Trailing pixel data")


def snapshot(plane: PixelPlane, layer: Int, keys: List[Int], first: Int) raises -> List[UInt8]:
    """One bounded copy step. Reuse patch runs against a blank backing store."""
    if not (0 <= first < len(keys) and 0 <= layer < MAX_LAYERS):
        raise Error("Invalid pixel snapshot range")
    var stop = min(len(keys),first+TILES_PER_BLOCK)
    var data = List[UInt8](capacity=HEADER)
    data.append(SNAPSHOT)
    data.append(SRGB8_V1)
    data.append(UInt8(layer))
    _put(data,UInt64(stop-first),4)
    var writer = SnapshotWriter()
    for i in range(first,stop):
        writer.write(plane,keys[i],data,MAX_RECORD_BYTES)
    return data^


def load_snapshot(mut plane: PixelPlane, layer: Int, remaining: Int, data: List[UInt8]) raises -> Int:
    if (not HEADER <= len(data) <= MAX_RECORD_BYTES or data[0] != SNAPSHOT or data[1] != SRGB8_V1
            or Int(data[2]) != layer):
        raise Error("Missing pixel snapshot")
    var count = Int(_unsigned(data,3,4))
    if not 1 <= count <= min(TILES_PER_BLOCK,remaining):
        raise Error("Invalid snapshot tile count")
    plane.begin()
    try:
        _apply(plane,data,count)
        plane.install_initial()
    except error:
        plane.cancel()
        raise error^
    return remaining-count


def place(plane: PixelPlane, layer: Int, limit: Int = MAX_RECORD_BYTES) raises -> List[UInt8]:
    """One self-contained layer. Store pixels only, independent of source metadata."""
    if not PLACE_HEADER <= limit <= MAX_RECORD_BYTES:
        raise Error("Invalid image record limit")
    if plane.mask.present():
        raise Error("Cannot place masked image data")
    var data = create(layer,plane.width,plane.height)
    data[0] = PLACE
    _put(data,UInt64(plane.tile_count()),4)
    var writer = SnapshotWriter()
    var keys = plane.stored_keys()
    for key in keys:
        writer.write(plane,key,data,limit)
    return data^


# Store coverage, never rerun floating-point selection geometry at replay.
# Tile coordinates and run counts use the PATCH header layout. Zero runs
# reference a whole source tile. Otherwise (UInt16 count, UInt8 coverage)
# pairs describe exactly SAMPLES cells, including padding at image edges.
struct SelectionCopy(Movable):
    var layer: Int
    var data: List[UInt8]
    var _limit: Int
    var _selection: PixelMarquee
    var _plane: PixelPlane
    var _keys: List[Int]
    var _next: Int
    var _mask: List[UInt8]

    def __init__(out self, book: Studio, region: PixelMarquee,
                 limit: Int = MAX_RECORD_BYTES) raises:
        var layer = book.current_layer
        if (not region.active() or not book.pixel_editable(layer) or len(book.layers) >= MAX_LAYERS
                or not HEADER <= limit <= MAX_RECORD_BYTES):
            raise Error("Select part of an editable pixel layer to copy")
        var origin = book.layers[layer].origin
        ref source = book.planes[book.layers[layer].plane]
        self.layer = layer
        self._selection = region.local(origin.x,origin.y)
        self._limit = limit
        var free = book.pixel_budget-book.pixel_bytes()-source.mask.payload_bytes()-source.effects.payload_bytes()
        self._plane = PixelPlane(source.width,source.height,free)
        self._keys = source.stored_keys()
        self._next = 0
        self._mask = List[UInt8](capacity=SAMPLES)
        self.data = [COPY_AREA,SRGB8_V1,UInt8(layer),0,0,0,0]

    def advance(mut self, book: Studio, tiles: Int) raises -> Bool:
        ref source = book.planes[book.layers[self.layer].plane]
        for _ in range(tiles):
            if self._next == len(self._keys):
                break
            var key = self._keys[self._next]
            self._next += 1
            if not source.tile_mask(key,self._selection,self._mask):
                continue
            var box = source.stored_bounds(key)
            var tx = box.x//TILE_SIDE
            var ty = box.y//TILE_SIDE
            if not self._plane.copy_masked_tile(source,tx,ty,self._mask):
                continue
            reserve_span(self.data,TILE_HEADER,self._limit)
            _put(self.data,UInt64(tx),2)
            _put(self.data,UInt64(ty),2)
            var offset = len(self.data)
            _put(self.data,0,2)
            var i = 0
            while i < len(self._mask):
                var end = i+1
                while end < len(self._mask) and self._mask[end] == self._mask[i]:
                    end += 1
                reserve_span(self.data,3,self._limit)
                _put(self.data,UInt64(end-i),2)
                self.data.append(self._mask[i])
                i = end
            set_field(self.data,offset,(len(self.data)-offset-2)//3,2)
        if self._next != len(self._keys):
            return False
        if not self._plane.tile_count():
            raise Error("No pixels in the selection")
        set_field(self.data,3,self._plane.tile_count(),4)
        return True

    def publish(deinit self, mut book: Studio) raises -> List[UInt8]:
        if self._next != len(self._keys) or not self._plane.tile_count():
            raise Error("Incomplete pixel selection")
        book.place_pixel_copy(self.layer,self._plane^)
        return self.data^


def _read_masks(mut plane: PixelPlane, source: PixelPlane, data: List[UInt8],
                count: Int, start: Int) raises -> Int:
    var mask = List[UInt8](capacity=SAMPLES)
    var cursor = start
    for _ in range(count):
        if cursor+TILE_HEADER > len(data):
            raise Error("Truncated selection tile")
        var tx = Int(_unsigned(data,cursor,2))
        var ty = Int(_unsigned(data,cursor+2,2))
        var runs = Int(_unsigned(data,cursor+4,2))
        cursor += TILE_HEADER
        if runs > SAMPLES or cursor+3*runs > len(data):
            raise Error("Invalid selection runs")
        mask.clear()
        for _ in range(runs):
            var n = Int(_unsigned(data,cursor,2))
            if not 1 <= n <= SAMPLES-len(mask):
                raise Error("Invalid selection coverage")
            for _ in range(n):
                mask.append(data[cursor+2])
            cursor += 3
        if (runs and len(mask) != SAMPLES) or not plane.copy_masked_tile(source,tx,ty,mask):
            raise Error("Incomplete or empty selection tile")
    return cursor


def decode(mut book: Studio, var data: List[UInt8]) raises:
    comptime assert TILE_SIDE == 64
    if staged(data):
        var reader = LayerReader(book,data^)
        while not reader.advance(book):
            pass
        reader.publish(book)
        return
    if len(data) >= EFFECT_PREFIX and data[0] == EFFECT_CHANGE and data[1] == SRGB8_V1:
        book.set_effects(Int(data[2]),read_recipe(data,EFFECT_PREFIX),book.revision)
        return
    if len(data) == DUPLICATE_BYTES and data[0] == DUPLICATE and data[1] == SRGB8_V1:
        book.duplicate_pixels(Int(data[2]))
        return
    if not HEADER <= len(data) <= MAX_RECORD_BYTES or data[1] != SRGB8_V1:
        raise Error("Invalid pixel record")
    var layer = Int(data[2])
    if data[0] == MOVE:
        if len(data) != MOVE_BYTES:
            raise Error("Invalid pixel layer move")
        book.move_pixels(layer,read_origin(data,3))
        return
    if data[0] == CREATE:
        if len(data) != CREATE_BYTES or layer != len(book.layers):
            raise Error("Invalid new pixel layer")
        book.add_pixel_layer(Int(_unsigned(data,3,4)),Int(_unsigned(data,7,4)))
        return
    var count = _patch_count(data,book.pixel_budget-book.pixel_bytes())
    book.begin_pixels(layer)
    try:
        _apply(book.planes[book.layers[layer].plane],data,count)
        if not book.commit_pixels():
            raise Error("Expected changed pixels")
    except error:
        book.cancel_pixels()
        raise error^
