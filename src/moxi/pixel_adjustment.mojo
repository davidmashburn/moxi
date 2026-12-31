"""Sparse, resumable edits to visible pixels in an RGBA8 plane."""
from std.collections import List
from std.math import pow
from .srgb import linear_srgb, srgb_byte
from .hsl import adjust_rgb
from .pixel_histogram import PixelHistogram
from .pixel_lasso import MaskRow
from .pixel_levels import PixelLevels
from .pixel_curves import PixelCurves
from .pixel_temperature import PixelTemperature
from .pixel_mixer import PixelMixer, MixerTable
from .pixel_neighborhood import BoxFilter, MAX_RADIUS, MAX_SHARPEN, SHARPEN_RADIUS
from .pixel_tone import luma
from .pixel_tiles import PixelPlane, TILE_SIDE


comptime BRIGHTNESS = 0
comptime CONTRAST = 1
comptime GRAYSCALE = 2
comptime NEGATIVE = 3
comptime CLEAR = 4
comptime HUE = 5
comptime SATURATION = 6
comptime THRESHOLD = 7
comptime BLUR = 8
comptime SHARPEN = 9
comptime LEVELS = SHARPEN+1
comptime CURVES = LEVELS+1
comptime EXPOSURE = CURVES+1
comptime MIXER = EXPOSURE+1
comptime TEMPERATURE = MIXER+1
comptime COUNT = TEMPERATURE+1
comptime STOP = 100
comptime MAX_EXPOSURE = 10*STOP
comptime BLACK_SCALE = 1000
comptime BLACK_LIMIT = BLACK_SCALE//10


def per_channel(kind: Int) -> Bool:
    return kind == LEVELS or kind == CURVES


def _separate_curves(kind: Int) -> Bool:
    return kind == TEMPERATURE or per_channel(kind)


def minimum(kind: Int) -> Int:
    if kind == EXPOSURE:
        return -MAX_EXPOSURE
    if kind == HUE:
        return -180
    return -100 if kind == BRIGHTNESS or kind == CONTRAST or kind == SATURATION else 0


def maximum(kind: Int) -> Int:
    if kind == MIXER or _separate_curves(kind):
        return 0
    if kind == EXPOSURE:
        return MAX_EXPOSURE
    if kind == BLUR:
        return MAX_RADIUS
    if kind == SHARPEN:
        return MAX_SHARPEN
    return 180 if kind == HUE else 255 if kind == THRESHOLD else 100


def default_amount(kind: Int) -> Int:
    if kind == EXPOSURE or kind == MIXER or _separate_curves(kind):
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


struct PixelAdjustment(Movable):
    """Work against the pre-edit tiles. Publication belongs to the caller.

    Brightness interpolates toward black or white. Contrast scales encoded
    channels about 127.5 by 0..2. Hue and saturation use the same HSL
    adjustments as the vector palette. Threshold includes the cutoff.
    Blur uses a square neighborhood. Sharpen adds the difference from
    a local mean, leaving alpha intact. Both sample across tile edges.
    Selection coverage interpolates the final sample once.
    """
    var kind: Int
    var amount: Int
    var temperature: PixelTemperature
    var mixer: PixelMixer
    var _mix_table: Optional[MixerTable]
    var black: Int
    var levels: PixelLevels
    var histogram: PixelHistogram
    var _identity: Bool
    var _window: Optional[BoxFilter]
    var _curve: List[Int]
    var _keys: List[Int]
    var _next: Int
    var _row: List[UInt32]

    def __init__(out self, plane: PixelPlane, kind: Int, amount: Int,
                 levels: PixelLevels = PixelLevels(), curves: PixelCurves = PixelCurves(),
                 black: Int = 0, mixer: PixelMixer = PixelMixer(),
                 temperature: PixelTemperature = PixelTemperature()) raises:
        if not (0 <= kind < COUNT and minimum(kind) <= amount <= maximum(kind)):
            raise Error("Invalid pixel adjustment")
        if not -BLACK_LIMIT <= black <= BLACK_LIMIT or (black and kind != EXPOSURE):
            raise Error("Invalid exposure black level")
        if not mixer.valid() or (kind != MIXER and mixer != PixelMixer()):
            raise Error("Invalid channel mixer")
        if not temperature.valid() or (kind != TEMPERATURE and temperature != PixelTemperature()):
            raise Error("Invalid color temperature")
        self.temperature = temperature
        self.mixer = mixer
        self._mix_table = None
        self.black = black
        self.kind = kind
        self.amount = amount
        self.levels = levels
        var unchanged = ((kind == EXPOSURE and not amount and not black)
                         or (kind == MIXER and mixer.identity())
                         or (kind == TEMPERATURE and temperature.original == temperature.intended))
        self._keys = List[Int]() if unchanged else plane.stored_keys()
        self._next = 0
        self._row = List[UInt32](length=TILE_SIDE,fill=0)
        self._curve = List[Int](capacity=768 if _separate_curves(kind) else 256)
        self._window = None
        self._identity = False
        self.histogram = PixelHistogram()
        if per_channel(kind):
            self._map(levels,curves)
            return
        if kind == TEMPERATURE:
            if not unchanged:
                temperature.append_curves(self._curve)
            return
        if kind == MIXER:
            if not unchanged:
                self._mix_table = MixerTable(mixer)
            return
        if kind == EXPOSURE:
            if unchanged:
                return
            # One stop doubles linear light at a zero black point. Build the
            # transfer once so the tile loop only needs a table lookup.
            var floor = Float64(black)/BLACK_SCALE
            var white = pow(Float64(2),-Float64(amount)/STOP)
            var range_width = max(Float64(0.000001),white-floor)
            for i in range(256):
                self._curve.append(srgb_byte((linear_srgb(UInt32(i))-floor)/range_width))
            return
        if kind == BLUR or kind == SHARPEN:
            if amount:
                self._window = BoxFilter(amount,0) if kind == BLUR else BoxFilter(SHARPEN_RADIUS,amount)
            else:
                self._next = len(self._keys)
            return
        for v in range(256):
            var result = v
            if kind == BRIGHTNESS:
                result = (v*(100-abs(amount))+255*max(0,amount)+50)//100
            elif kind == CONTRAST:
                result = min(255,max(0,(v*200+(2*v-255)*amount+100)//200))
            elif kind == NEGATIVE:
                result = (v*(100-amount)+(255-v)*amount+50)//100
            elif kind == CLEAR:
                result = (v*(100-amount)+50)//100
            self._curve.append(result)

    def _map(mut self, levels: PixelLevels, curves: PixelCurves) raises:
        if not self.histogram.ready:
            self.histogram.start()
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
        if self.kind == CLEAR:
            return (old & 0xFFFFFF00) | UInt32(_mix(alpha,self._curve[alpha],weight))
        if self.kind == MIXER:
            var mixed = self._mix_table.value().apply(old)
            if weight == 255:
                return mixed
            var faded = UInt32(alpha)
            comptime for c in range(3):
                var shift = UInt32(8+8*c)
                faded |= UInt32(_mix(Int((old >> shift) & 255),Int((mixed >> shift) & 255),weight)) << shift
            return faded
        var gray = 0
        var rgb = UInt32(0)
        if self.kind == HUE or self.kind == SATURATION:
            rgb = adjust_rgb(old & 0xFFFFFF00,self.amount if self.kind == HUE else 0,
                             self.amount if self.kind == SATURATION else 0,0)
        elif self.kind == GRAYSCALE or self.kind == THRESHOLD:
            gray = luma(old)
        var result = UInt32(alpha)
        comptime for c in range(3):
            var shift = UInt32(8+8*c)
            var before = Int((old >> shift) & 255)
            var after = self._curve[before+(256*c if _separate_curves(self.kind) else 0)]
            if self.kind == GRAYSCALE:
                after = (before*(100-self.amount)+gray*self.amount+50)//100
            elif self.kind == THRESHOLD:
                after = 255 if gray >= self.amount else 0
            elif self.kind == HUE or self.kind == SATURATION:
                after = Int((rgb >> shift) & 255)
            result |= UInt32(_mix(before,after,weight)) << shift
        return result

    def advance(mut self, mut plane: PixelPlane, tiles: Int) raises -> Bool:
        """Skip tiles outside the effect footprint. On error discard the preview."""
        try:
            if self._window:
                return self._window.value().advance(plane,self._keys,tiles)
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
            var bounds = plane.stored_bounds(self._keys[self._next])
            self._next += 1
            if not plane.may_paint(bounds):
                continue
            var width = bounds.right-bounds.x
            for y in range(bounds.y,bounds.bottom):
                var locked = plane.row_before_edit(bounds.x,y,self._row)
                if locked and self.kind == CLEAR:
                    raise Error("Unlock alpha to clear pixels")
                var selected = MaskRow(0)
                var level = plane.paint_span(bounds.x,y,width,selected)
                if not level:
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
