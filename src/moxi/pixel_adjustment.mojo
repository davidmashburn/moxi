"""Sparse, resumable edits to visible pixels in an RGBA8 plane."""
from std.memory import ArcPointer
from .srgb import LinearSRGB
from std.collections import List
from .pixel_effects import (PixelEffect, RGBTable, BRIGHTNESS, CONTRAST, NEGATIVE, EXPOSURE, MIXER, TEMPERATURE, LEVELS, CURVES,
                            STOP, MAX_EXPOSURE, BLACK_SCALE, BLACK_LIMIT, COLORIZE, POSTERIZE, MIN_POSTERIZE, MAX_POSTERIZE)
from .pixel_color import GRAYSCALE, GrayMode, HUE, SATURATION, THRESHOLD, cross_channel
from . import pixel_color
from .pixel_histogram import PixelHistogram
from .pixel_lasso import MaskRow
from .pixel_levels import PixelLevels
from .pixel_curves import PixelCurves
from .pixel_color_to_alpha import ColorToAlpha
from .pixel_threshold import ThresholdOptions
from .pixel_colorize import PixelColorize
from .pixel_tone import luma
from .pixel_temperature import PixelTemperature
from .pixel_mixer import PixelMixer, MixerTable
from .pixel_neighborhood import BoxFilter, MAX_RADIUS, MAX_SHARPEN, SHARPEN_RADIUS
from .pixel_tiles import PixelPlane, TILE_SIDE


# Configured from the Fill tool, outside the numbered Adjust presets.
comptime GRADIENT_MAP = -2
comptime MAP_SAMPLES = 256
# A precomputed transfer is a replay input, outside the interactive tools.
comptime RGB_LOOKUP = -1
comptime SHARED_LOOKUP_BYTES = 256
comptime SPLIT_LOOKUP_BYTES = 3*SHARED_LOOKUP_BYTES
comptime CLEAR = 4
comptime BLUR = 8
comptime SHARPEN = 9
comptime COLOR_TO_ALPHA = TEMPERATURE+1
comptime EQUALIZE = POSTERIZE+1
comptime COUNT = COLORIZE+1


def needs_unlocked_alpha(kind: Int) -> Bool:
    return kind == CLEAR or kind == COLOR_TO_ALPHA


def per_channel(kind: Int) -> Bool:
    return kind == LEVELS or kind == CURVES


def _separate_curves(kind: Int) -> Bool:
    return kind == TEMPERATURE or per_channel(kind)


def _rgb_transfer(kind: Int) -> Bool:
    return (kind == BRIGHTNESS or kind == CONTRAST or kind == NEGATIVE or kind == POSTERIZE
            or kind == EXPOSURE or kind == EQUALIZE or _separate_curves(kind))


def minimum(kind: Int) -> Int:
    if kind == POSTERIZE:
        return MIN_POSTERIZE
    if kind == EXPOSURE:
        return -MAX_EXPOSURE
    if cross_channel(kind):
        return pixel_color.minimum(kind)
    return -100 if kind == BRIGHTNESS or kind == CONTRAST else 0


def maximum(kind: Int) -> Int:
    if kind == POSTERIZE:
        return MAX_POSTERIZE
    if kind == MIXER or kind == COLOR_TO_ALPHA or kind == COLORIZE or _separate_curves(kind):
        return 0
    if kind == EXPOSURE:
        return MAX_EXPOSURE
    if kind == BLUR:
        return MAX_RADIUS
    if kind == SHARPEN:
        return MAX_SHARPEN
    return pixel_color.maximum(kind) if cross_channel(kind) else 100


def default_amount(kind: Int) -> Int:
    if kind == POSTERIZE:
        return 4
    if kind == EXPOSURE or kind == MIXER or kind == COLOR_TO_ALPHA or kind == COLORIZE or _separate_curves(kind):
        return 0
    if kind == HUE:
        return 60
    if kind == THRESHOLD:
        return 128
    if kind == BLUR:
        return 4
    return 20 if minimum(kind) < 0 else 100


def _mix(a: Int, b: Int, weight: Int) -> Int:
    return (a*(255-weight)+b*weight+127)//255


def _blend_rgb(old: UInt32, mixed: UInt32, weight: Int) -> UInt32:
    var faded = old & 255
    if weight == 255:
        return (mixed & 0xFFFFFF00) | faded
    comptime for c in range(3):
        var shift = UInt32(8+8*c)
        faded |= UInt32(_mix(Int((old >> shift) & 255),Int((mixed >> shift) & 255),weight)) << shift
    return faded


struct PixelAdjustment(Movable):
    """Work against the pre-edit tiles. Publication belongs to the caller.

    Brightness interpolates toward black or white. Contrast scales encoded
    channels about 127.5 by 0..2. Hue and saturation use the same HSL
    adjustments as the vector palette. Threshold includes the cutoff.
    Blur uses a square neighborhood. Sharpen adds the difference from
    a local square mean of adjustable radius, leaving alpha intact. Both
    sample across tile edges.
    Selection coverage interpolates the final sample once.
    """
    var kind: Int
    var amount: Int
    var gray_mode: GrayMode
    var threshold: ThresholdOptions
    var colorize: PixelColorize
    var removal: ColorToAlpha
    var temperature: PixelTemperature
    var mixer: PixelMixer
    var _light: Optional[ArcPointer[LinearSRGB]]
    var _mix_table: Optional[MixerTable]
    var black: Int
    var levels: PixelLevels
    var histogram: PixelHistogram
    var _identity: Bool
    var gaussian: Bool
    var sharpen_radius: Int
    var _window: Optional[BoxFilter]
    var _ramp: List[UInt32]
    var _curve: List[Int]
    var _table: Optional[RGBTable]
    var _keys: List[Int]
    var _next: Int
    var _visible_end: Int
    var _row: List[UInt32]

    def __init__(out self, plane: PixelPlane, kind: Int, amount: Int,
                 levels: PixelLevels = PixelLevels(), curves: PixelCurves = PixelCurves(),
                 black: Int = 0, mixer: PixelMixer = PixelMixer(),
                 temperature: PixelTemperature = PixelTemperature(),
                 removal: ColorToAlpha = ColorToAlpha(),
                 lookup: List[UInt8] = List[UInt8](),
                 colorize: PixelColorize = PixelColorize(),
                 threshold: ThresholdOptions = ThresholdOptions(),
                 gray_mode: GrayMode = GrayMode.LUMA,
                 ramp: List[UInt32] = List[UInt32](), gaussian: Bool = False,
                 sharpen_radius: Int = SHARPEN_RADIUS) raises:
        comptime assert COLORIZE == EQUALIZE+1
        comptime assert POSTERIZE == COLOR_TO_ALPHA+1
        if len(ramp) != (MAP_SAMPLES if kind == GRADIENT_MAP else 0):
            raise Error("Expected 256 gradient samples only for a gradient map")
        if kind == GRADIENT_MAP:
            if amount or len(lookup):
                raise Error("Gradient samples include their own strength")
        elif kind == RGB_LOOKUP:
            if amount or (len(lookup) != SHARED_LOOKUP_BYTES and len(lookup) != SPLIT_LOOKUP_BYTES):
                raise Error("Expected one shared or three separate channel tables")
        elif len(lookup) or not (0 <= kind < COUNT and minimum(kind) <= amount <= maximum(kind)):
            raise Error("Invalid pixel adjustment")
        if not -BLACK_LIMIT <= black <= BLACK_LIMIT or (black and kind != EXPOSURE):
            raise Error("Invalid exposure black level")
        if not mixer.valid() or (kind != MIXER and mixer != PixelMixer()):
            raise Error("Invalid channel mixer")
        if not temperature.valid() or (kind != TEMPERATURE and temperature != PixelTemperature()):
            raise Error("Invalid color temperature")
        if not removal.valid() or (kind != COLOR_TO_ALPHA and removal != ColorToAlpha()):
            raise Error("Invalid color to alpha settings")
        if not colorize.valid() or (kind != COLORIZE and colorize != PixelColorize()):
            raise Error("Invalid colorize settings")
        if ((kind == THRESHOLD and not threshold.valid(amount))
                or (kind != THRESHOLD and threshold != ThresholdOptions())):
            raise Error("Invalid threshold range or channel")
        if not gray_mode.valid() or (kind != GRAYSCALE and gray_mode != GrayMode.LUMA):
            raise Error("Invalid grayscale mode")
        self._light = None
        if gray_mode == GrayMode.LUMINANCE and amount:
            self._light = Optional(ArcPointer(LinearSRGB()))
        if gaussian and kind != BLUR and kind != SHARPEN:
            raise Error("Gaussian requires blur or sharpen")
        if (not 1 <= sharpen_radius <= MAX_RADIUS
                or (kind != SHARPEN and sharpen_radius != SHARPEN_RADIUS)):
            raise Error("Invalid sharpen radius")
        self.sharpen_radius = sharpen_radius
        self.gaussian = gaussian
        self.gray_mode = gray_mode
        self.threshold = threshold
        self.colorize = colorize
        self.removal = removal
        self.temperature = temperature
        self.mixer = mixer
        self._mix_table = None
        self.black = black
        self.kind = kind
        self.amount = amount
        self.levels = levels
        var unchanged = ((kind == EXPOSURE and not amount and not black)
                         or (kind == POSTERIZE and amount == MAX_POSTERIZE)
                         or (kind == MIXER and mixer.identity())
                         or (kind == TEMPERATURE and temperature.original == temperature.intended))
        self._keys = List[Int]() if unchanged else plane.stored_keys()
        self._next = 0
        self._visible_end = len(self._keys)
        self._row = List[UInt32](length=TILE_SIDE,fill=0)
        self._curve = List[Int]()
        self._table = None
        self._window = None
        self._identity = False
        self.histogram = PixelHistogram()
        self._ramp = ramp.copy()
        if kind == GRADIENT_MAP:
            return
        if kind == RGB_LOOKUP:
            self._curve = List[Int](capacity=len(lookup))
            for value in lookup:
                self._curve.append(Int(value))
            return
        if kind == COLORIZE:
            self._ramp.reserve(MAP_SAMPLES)
            for gray in range(MAP_SAMPLES):
                self._ramp.append(colorize.rgb(gray) | 255)
            return
        if kind == EQUALIZE:
            self.equalize_strength(amount)
            return
        if kind == COLOR_TO_ALPHA or cross_channel(kind):
            return
        if kind == MIXER:
            if not unchanged:
                self._mix_table = MixerTable(mixer)
            return
        self._curve = List[Int](capacity=768 if _separate_curves(kind) else 256)
        if per_channel(kind):
            self._map(levels,curves)
            return
        if _rgb_transfer(kind):
            if not unchanged:
                PixelEffect(kind,amount,black,temperature).append_curves(self._curve)
            return
        if kind == BLUR or kind == SHARPEN:
            if amount:
                self._window = BoxFilter(amount,0,gaussian) if kind == BLUR else BoxFilter(sharpen_radius,amount,gaussian)
            else:
                self._next = len(self._keys)
            return
        for v in range(256):
            var result = v
            if kind == CLEAR:
                result = (v*(100-amount)+50)//100
            self._curve.append(result)

    def equalize_strength(mut self, amount: Int) raises:
        """Rebuild against the same source and selection after canceling any writes."""
        if self.kind != EQUALIZE or not 0 <= amount <= 100:
            raise Error("Expected Equalize strength in percent")
        self.amount = amount
        self._table = None
        self._curve.clear()
        if not amount:
            self._next = len(self._keys)
        elif self.histogram.ready:
            self.histogram.equalize(amount,self._curve)
            self._next = 0 if len(self._curve) else len(self._keys)
        else:
            self.histogram.start()
            self._next = 0
            self._identity = True

    def _map(mut self, levels: PixelLevels, curves: PixelCurves) raises:
        if not self.histogram.ready:
            self.histogram.start()
        self._table = None
        self._curve.clear()
        if self.kind == LEVELS:
            levels.append_curves(self._curve)
        else:
            curves.append_curves(self._curve)

        # An unmodified curve needs only the first histogram scan. Resetting
        # to it later can finish immediately once pending tiles are canceled.
        self._identity = True
        for i in range(len(self._curve)):
            if self._curve[i] != i%256:
                self._identity = False
                break
        if self._identity and self.histogram.ready:
            self._next = len(self._keys)

    def remap(mut self, plane: PixelPlane, levels: PixelLevels = PixelLevels(),
              curves: PixelCurves = PixelCurves()) raises:
        """Restart a canceled preview against the same source and selection.

        The input distribution is independent of the transfer function.
        Incomplete samples are discarded if a slider interrupted the scan.
        """
        if not per_channel(self.kind):
            raise Error("Expected Levels or Curves")
        self.levels = levels
        self._keys = plane.stored_keys()
        self._next = 0
        self._map(levels,curves)

    def _color(self, old: UInt32, weight: Int) -> UInt32:
        var alpha = Int(old & 255)
        if self.kind == COLOR_TO_ALPHA:
            return self.removal.apply(old,weight)
        if self.kind == CLEAR:
            return (old & 0xFFFFFF00) | UInt32(_mix(alpha,self._curve[alpha],weight))
        if self.kind == GRADIENT_MAP or self.kind == COLORIZE:
            # Ramp opacity attenuates the recoloring, never the source alpha.
            var sample = self._ramp[luma(old)]
            return _blend_rgb(old,sample,(weight*Int(sample & 255)+127)//255)
        if self.kind == MIXER or cross_channel(self.kind):
            var mixed = (self._mix_table.value().apply(old) if self.kind == MIXER
                         else pixel_color.apply(self.kind,self.amount,old,self.threshold,self.gray_mode,self._light))
            return _blend_rgb(old,mixed,weight)
        var result = UInt32(alpha)
        comptime for c in range(3):
            var shift = UInt32(8+8*c)
            var before = Int((old >> shift) & 255)
            var after = self._curve[before+(256*c if len(self._curve) == SPLIT_LOOKUP_BYTES else 0)]
            result |= UInt32(_mix(before,after,weight)) << shift
        return result

    def finished_lookup(self, plane: PixelPlane) -> List[UInt8]:
        """Capture the actual byte mapping, independent of floating-point math.

        One shared table, or three tables in blue, green, red order.
        Neutral exposure, temperature and posterize skip table construction and
        return an empty list. Callers only need a table for pending edits.
        A partial scan, selected edit or non-RGB operation has no table.
        """
        if (self._next != len(self._keys) or not plane.whole_layer_edit(preserves_alpha=True)
                or not (_rgb_transfer(self.kind) or self.kind == RGB_LOOKUP)):
            return List[UInt8]()
        var values = List[UInt8](capacity=len(self._curve))
        for value in self._curve:
            values.append(UInt8(value))
        return values^

    def finished_map(self, plane: PixelPlane) -> List[UInt32]:
        if (self.kind == GRADIENT_MAP and self._next == len(self._keys)
                and plane.whole_layer_edit(preserves_alpha=True)):
            return self._ramp.copy()
        return List[UInt32]()

    def finished_filter(self, plane: PixelPlane) -> Bool:
        # Replay restores the layer's alpha lock before running the filter.
        return (self._window and self._window.value().complete(len(self._keys))
                and plane.whole_layer_edit(preserves_alpha=True))

    def finished_monochrome(self, plane: PixelPlane) -> Bool:
        return ((self.kind == GRAYSCALE or self.kind == THRESHOLD)
                and self._next == len(self._keys) and plane.whole_layer_edit(preserves_alpha=True))

    def finished_colorize(self, plane: PixelPlane) -> Optional[PixelColorize]:
        if (self.kind == COLORIZE and self._next == len(self._keys)
                and plane.whole_layer_edit(preserves_alpha=True)):
            return self.colorize
        return None

    def finished_removal(self, plane: PixelPlane) -> Optional[ColorToAlpha]:
        if self.kind == COLOR_TO_ALPHA and self._next == len(self._keys) and plane.whole_layer_edit():
            return self.removal
        return None

    def prioritize(mut self, plane: PixelPlane, left: Float64, top: Float64,
                   right: Float64, bottom: Float64, moved: Bool) raises:
        """Move visible source tiles ahead of unvisited ones without copying pixels.

        Only the suffix can change during a scan. A new adjustment or histogram
        pass starts at zero. Sharpen only visits stored tiles, whereas blur
        can also affect previously empty neighbors.
        """
        var first = self._next
        if self._window:
            if self.kind == BLUR:
                self._window.value().focus_blur(plane,self._keys,left,top,right,bottom,moved)
                return
            first = self._window.value().source_index()
        if first and not moved:
            return
        self._visible_end = len(self._keys)
        if (not (left < right and top < bottom)
                or (left <= 0 and top <= 0 and right >= Float64(plane.width)
                    and bottom >= Float64(plane.height))):
            return
        self._visible_end = first
        for i in range(first,len(self._keys)):
            var box = plane.stored_bounds(self._keys[i])
            if (Float64(box.x) < right and Float64(box.y) < bottom
                    and Float64(box.right) > left and Float64(box.bottom) > top):
                var key = self._keys[i]
                self._keys[i] = self._keys[self._visible_end]
                self._keys[self._visible_end] = key
                self._visible_end += 1

    def offscreen_lookup(self, plane: PixelPlane) -> Bool:
        return (self._next >= self._visible_end and (self._table or len(self._ramp))
                and plane.whole_layer_edit(preserves_alpha=True))

    def advance(mut self, mut plane: PixelPlane, tiles: Int) raises -> Bool:
        """Skip tiles outside the effect footprint. On error discard the preview."""
        try:
            if self._window:
                return self._window.value().advance(plane,self._keys,tiles)
            if self.kind == EQUALIZE and self.amount and not self.histogram.ready:
                # Collect first without writing. The next slice maps against
                # the complete distribution using the same bounded tile list.
                if not self._advance[True](plane,tiles):
                    return False
                self.histogram.ready = True
                self.equalize_strength(self.amount)
                return self._next == len(self._keys)
            if per_channel(self.kind) and not self.histogram.ready:
                self.histogram.ready = self._advance[True](plane,tiles)
                return self.histogram.ready
            return self._advance[False](plane,tiles)
        except error:
            plane.cancel()
            raise error^

    def _advance[collect: Bool](mut self, mut plane: PixelPlane, tiles: Int) raises -> Bool:
        for _ in range(tiles):
            if self._next == len(self._keys):
                break
            var key = self._keys[self._next]
            self._next += 1
            comptime if not collect:
                if len(self._ramp) and plane.try_luma_table(key,self._ramp):
                    continue
            if ((_rgb_transfer(self.kind) or self.kind == RGB_LOOKUP)
                    and plane.whole_layer_edit(preserves_alpha=True)):
                comptime if collect:
                    if self._identity:
                        plane.count_input(key,self.histogram)
                        continue
                if not self._table:
                    self._table = RGBTable(self._curve)
                if plane.try_rgb_table(key,self._table.value()):
                    comptime if collect:
                        # Read committed samples even after staging the preview.
                        plane.count_input(key,self.histogram)
                    continue
            var bounds = plane.stored_bounds(key)
            if not plane.may_paint(bounds):
                continue
            var width = bounds.right-bounds.x
            for y in range(bounds.y,bounds.bottom):
                var locked = plane.row_before_edit(bounds.x,y,self._row)
                if locked and needs_unlocked_alpha(self.kind):
                    raise Error("Unlock alpha to change transparency")
                var selected = MaskRow(0)
                var level = plane.paint_span(bounds.x,y,width,selected)
                if not level:
                    continue
                if level == 255 and self.kind == COLOR_TO_ALPHA and self.removal.default_endpoint():
                    if self.removal.apply_endpoint_row(self._row,width):
                        plane.put_run(bounds.x,y,self._row,width)
                    continue
                var changed = False
                for i in range(width):
                    var old = self._row[i]
                    if not (old & 255):
                        continue
                    var weight = level if level >= 0 else Int(selected[i])
                    if not weight:
                        continue
                    comptime if collect:
                        self.histogram.count(old,weight)
                        if self._identity:
                            continue
                    var color = self._color(old,weight)
                    changed = changed or color != old
                    self._row[i] = color
                if changed:
                    plane.put_run(bounds.x,y,self._row,width)
        return self._next == len(self._keys)
