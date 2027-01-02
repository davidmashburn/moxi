"""Editable, alpha-preserving layer effects on straight RGBA8 pixels.

Entries run bottom to top. Compile independent channel curves once at edit
time. Cross-channel operations separate runs of fused curves. Each step
rounds exactly as a direct edit, without a preview-sized image.
"""
from std.memory import ArcPointer
from std.collections import Optional
from std.math import pow
from .srgb import linear_srgb, srgb_byte, LinearSRGB
from .pixel_mixer import PixelMixer, MixerMatrix
from .pixel_histogram import PixelHistogram
from .pixel_levels import PixelLevels, CHANNELS
from .compositing import BlendMode
from .pixel_composite import PixelComposite
from .pixel_curves import PixelCurves
from . import pixel_color
from .pixel_color import cross_channel, HUE, SATURATION, GRAYSCALE, GrayMode, THRESHOLD
from .pixel_threshold import ThresholdOptions
from .pixel_colorize import PixelColorize
from .pixel_tone import luma
from .pixel_temperature import PixelTemperature


comptime MAX_EFFECTS = 8
comptime BRIGHTNESS = 0
comptime CONTRAST = 1
comptime NEGATIVE = 3
comptime LEVELS = 10
comptime CURVES = 11
comptime EXPOSURE = 12
comptime MIXER = EXPOSURE+1
comptime TEMPERATURE = 14
# Kind 15 is the destructive Color to Alpha adjustment.
comptime POSTERIZE = 16
# Kind 17 is the selection-dependent Equalize adjustment.
comptime COLORIZE = 18
comptime MIN_POSTERIZE = 2
comptime MAX_POSTERIZE = 256
comptime FULL_OPACITY = 100
comptime STOP = 100
comptime MAX_EXPOSURE = 10*STOP
comptime BLACK_SCALE = 1000
comptime BLACK_LIMIT = BLACK_SCALE//10


@fieldwise_init
struct _ToneControls(Movable):
    """Only Levels and Curves need a larger, shared set of controls."""
    var levels: PixelLevels
    var curves: PixelCurves


@fieldwise_init
struct _MixerControls(Movable):
    var spec: PixelMixer
    var matrix: MixerMatrix


struct PixelEffect(ImplicitlyCopyable, Equatable):
    var kind: Int
    var amount: Int
    var black: Int
    var gray_mode: GrayMode
    var threshold: ThresholdOptions
    var colorize: PixelColorize
    var temperature: PixelTemperature
    var enabled: Bool
    var opacity: Int
    var mode: BlendMode
    var _tones: Optional[ArcPointer[_ToneControls]]
    var _mixer: Optional[ArcPointer[_MixerControls]]

    def __init__(out self, kind: Int, amount: Int, black: Int = 0,
                 temperature: PixelTemperature = PixelTemperature(), enabled: Bool = True,
                 opacity: Int = FULL_OPACITY, mode: BlendMode = BlendMode.NORMAL,
                 colorize: PixelColorize = PixelColorize(),
                 threshold: ThresholdOptions = ThresholdOptions(),
                 gray_mode: GrayMode = GrayMode.LUMA):
        self.gray_mode = gray_mode
        self.threshold = threshold
        self.colorize = colorize
        self.kind = kind
        self.amount = amount
        self.black = black
        self.temperature = temperature
        self.enabled = enabled
        self.opacity = opacity
        self.mode = mode
        self._tones = None
        self._mixer = None

    def __init__(out self, levels: PixelLevels, enabled: Bool = True,
                 opacity: Int = FULL_OPACITY, mode: BlendMode = BlendMode.NORMAL):
        self = Self(LEVELS,0,enabled=enabled,opacity=opacity,mode=mode)
        self._tones = Optional(ArcPointer(_ToneControls(levels,PixelCurves())))

    def __init__(out self, curves: PixelCurves, enabled: Bool = True,
                 opacity: Int = FULL_OPACITY, mode: BlendMode = BlendMode.NORMAL):
        self = Self(CURVES,0,enabled=enabled,opacity=opacity,mode=mode)
        self._tones = Optional(ArcPointer(_ToneControls(PixelLevels(),curves)))

    def __init__(out self, mixer: PixelMixer, enabled: Bool = True,
                 opacity: Int = FULL_OPACITY, mode: BlendMode = BlendMode.NORMAL) raises:
        self = Self(MIXER,0,enabled=enabled,opacity=opacity,mode=mode)
        self._mixer = Optional(ArcPointer(_MixerControls(mixer,MixerMatrix(mixer))))

    def mixer(self) -> PixelMixer:
        return self._mixer.value()[].spec if self._mixer else PixelMixer()

    def levels(self) -> PixelLevels:
        return self._tones.value()[].levels if self._tones else PixelLevels()

    def curves(self) -> PixelCurves:
        return self._tones.value()[].curves if self._tones else PixelCurves()

    def __eq__(self, other: Self) -> Bool:
        if (self.kind != other.kind or self.amount != other.amount or self.black != other.black
                or self.gray_mode != other.gray_mode
                or self.colorize != other.colorize or self.threshold != other.threshold
                or self.temperature != other.temperature or self.enabled != other.enabled
                or self.opacity != other.opacity or self.mode != other.mode
                or Bool(self._tones) != Bool(other._tones) or Bool(self._mixer) != Bool(other._mixer)):
            return False
        if self._mixer and self.mixer() != other.mixer():
            return False
        return not self._tones or (self.levels() == other.levels() and self.curves() == other.curves())

    def valid(self) -> Bool:
        if not 0 <= self.opacity <= FULL_OPACITY or not self.mode.valid():
            return False
        if not self.gray_mode.valid() or (self.kind != GRAYSCALE and self.gray_mode != GrayMode.LUMA):
            return False
        if ((self.kind == THRESHOLD and not self.threshold.valid(self.amount))
                or (self.kind != THRESHOLD and self.threshold != ThresholdOptions())):
            return False
        if self.kind == COLORIZE:
            return (not self._tones and not self._mixer and not self.amount and not self.black
                    and self.temperature == PixelTemperature() and self.colorize.valid())
        if self.colorize != PixelColorize():
            return False
        if self.kind == MIXER or self._mixer:
            return (self.kind == MIXER and self._mixer and not self._tones
                    and not self.amount and not self.black and self.temperature == PixelTemperature()
                    and self.mixer().valid())
        if self._tones:
            if self.amount or self.black or self.temperature != PixelTemperature():
                return False
            if self.kind == LEVELS:
                var spec = self.levels()
                for i in range(CHANNELS):
                    if not spec[i].valid():
                        return False
                return self.curves() == PixelCurves()
            return self.kind == CURVES and self.levels() == PixelLevels()
        if self.kind == TEMPERATURE:
            return not self.amount and not self.black and self.temperature.valid()
        if self.temperature != PixelTemperature():
            return False
        if self.kind == EXPOSURE:
            return -MAX_EXPOSURE <= self.amount <= MAX_EXPOSURE and -BLACK_LIMIT <= self.black <= BLACK_LIMIT
        if self.black:
            return False
        if cross_channel(self.kind):
            return pixel_color.minimum(self.kind) <= self.amount <= pixel_color.maximum(self.kind)
        if self.kind == POSTERIZE:
            return MIN_POSTERIZE <= self.amount <= MAX_POSTERIZE
        if self.kind == NEGATIVE:
            return 0 <= self.amount <= 100
        return (self.kind == BRIGHTNESS or self.kind == CONTRAST) and -100 <= self.amount <= 100

    def append_curves(self, mut table: List[Int]) raises:
        """Share exact transfer functions with immediate adjustments."""
        if not self.valid() or self.kind == MIXER or self.kind == COLORIZE or cross_channel(self.kind):
            raise Error("Expected a per-channel layer effect")
        if self.kind == LEVELS:
            self.levels().append_curves(table)
        elif self.kind == CURVES:
            self.curves().append_curves(table)
        elif self.kind == TEMPERATURE:
            self.temperature.append_curves(table)
        elif self.kind == POSTERIZE:
            # Nearest evenly spaced sRGB level, rounded back to the nearest byte.
            var steps = self.amount-1
            for v in range(256):
                var level = (v*steps+127)//255
                table.append((level*255+steps//2)//steps)
        elif self.kind == EXPOSURE:
            # One stop doubles linear light at a zero black point.
            var floor = Float64(self.black)/BLACK_SCALE
            var white = pow(Float64(2),-Float64(self.amount)/STOP)
            var range_width = max(Float64(0.000001),white-floor)
            for i in range(256):
                table.append(srgb_byte((linear_srgb(UInt32(i))-floor)/range_width))
        else:
            var a = self.amount
            for v in range(256):
                if self.kind == BRIGHTNESS:
                    table.append((v*(100-abs(a))+255*max(0,a)+50)//100)
                elif self.kind == CONTRAST:
                    table.append(min(255,max(0,(v*200+(2*v-255)*a+100)//200)))
                else:
                    table.append((v*(100-a)+(255-v)*a+50)//100)


struct PixelEffects(Copyable, Movable, Equatable, Sized):
    """Small ordered recipe. Each entry stores the original settings."""
    var _items: List[PixelEffect]

    def __init__(out self):
        self._items = List[PixelEffect]()

    def __len__(self) -> Int:
        return len(self._items)

    def __eq__(self, other: Self) -> Bool:
        return self._items == other._items

    def get(self, index: Int) raises -> PixelEffect:
        if not 0 <= index < len(self):
            raise Error("Missing layer effect")
        return self._items[index]

    def append(mut self, effect: PixelEffect) raises:
        if len(self) >= MAX_EFFECTS or not effect.valid():
            raise Error("Cannot add layer effect")
        self._items.append(effect)

    def single(self, index: Int) raises -> Self:
        """Keep one editable entry without retaining compiled tables or pixels."""
        var result = Self()
        result.append(self.get(index))
        return result^

    def inserting(self, index: Int, other: Self) raises -> Self:
        """Insert the complete recipe before index. Both snapshots stay intact."""
        if not 0 <= index <= len(self) or len(other) > MAX_EFFECTS-len(self):
            raise Error("Cannot insert layer effects")
        var result = Self()
        for i in range(index):
            result.append(self._items[i])
        for item in other._items:
            result.append(item)
        for i in range(index,len(self)):
            result.append(self._items[i])
        return result^

    def replace(mut self, index: Int, effect: PixelEffect) raises:
        if not 0 <= index < len(self) or not effect.valid():
            raise Error("Cannot change layer effect")
        self._items[index] = effect

    def move(mut self, index: Int, target: Int) raises:
        if not 0 <= target < len(self):
            raise Error("Cannot move layer effect")
        var item = self.get(index)
        var step = 1 if target > index else -1
        for i in range(index,target,step):
            self._items[i] = self._items[i+step]
        self._items[target] = item

    def remove(mut self, index: Int) raises:
        self.move(index,len(self)-1)
        _ = self._items.pop()


def _mix(before: Int, after: Int, opacity: Int) -> Int:
    # Interpolate the rounded result of this entry with its own input.
    return (before*(FULL_OPACITY-opacity)+after*opacity+FULL_OPACITY//2)//FULL_OPACITY


struct _ChannelMap(Copyable, Movable):
    """One 768-byte lookup per independent run. Empty for a net identity."""
    var _bytes: List[UInt8]

    def __init__(out self):
        self._bytes = List[UInt8]()

    def __init__(out self, item: PixelEffect) raises:
        """Raw RGB output before a cross-channel blend or luma-indexed tint."""
        self._bytes = List[UInt8](capacity=768)
        if item.kind == COLORIZE:
            for gray in range(256):
                var rgb = item.colorize.rgb(gray)
                comptime for c in range(3):
                    self._bytes.append(UInt8((rgb >> UInt32(24-8*c)) & 255))
            return
        var curve = List[Int](capacity=768)
        item.append_curves(curve)
        for i in range(768):
            self._bytes.append(UInt8(curve[i%len(curve)]))

    def __init__(out self, stack: PixelEffects, start: Int, end: Int) raises:
        self._bytes = List[UInt8]()
        if start == end:
            return
        var values = List[UInt8](capacity=768)
        for i in range(768):
            values.append(UInt8(i%256))
        var curve = List[Int](capacity=768)
        for pos in range(start,end):
            ref item = stack._items[pos]
            if not item.enabled or not item.opacity or item.kind == MIXER or cross_channel(item.kind):
                continue
            curve.clear()
            item.append_curves(curve)
            var blend = PixelComposite(item.mode,item.opacity)
            for i in range(768):
                var offset = (i//256)*256 if len(curve) == 768 else 0
                var before = Int(values[i])
                var after = curve[offset+before]
                if item.mode == BlendMode.NORMAL:
                    values[i] = UInt8(_mix(before,after,item.opacity))
                else:
                    # For separable modes the other two channels cannot
                    # affect red. Compile once instead of blending per pixel.
                    var left = (UInt32(before) << 24) | 255
                    values[i] = UInt8(blend.filter_rgb(left,UInt32(after) << 24) >> 24)
        for i in range(768):
            if Int(values[i]) != i%256:
                self._bytes = values^
                return

    def active(self) -> Bool:
        return len(self._bytes) != 0

    def apply(self, color: UInt32) -> UInt32:
        if not self.active() or not (color & 255):
            return color
        var result = color & 255
        comptime for c in range(3):
            var shift = UInt32(8+8*c)
            result |= UInt32(self._bytes[c*256+Int((color >> shift) & 255)]) << shift
        return result

    def tint(self, color: UInt32) -> UInt32:
        var i = 3*luma(color)
        return ((UInt32(self._bytes[i]) << 24) | (UInt32(self._bytes[i+1]) << 16)
                | (UInt32(self._bytes[i+2]) << 8) | (color & 255))

    def is_inversion(self) -> Bool:
        if len(self._bytes) != 768:
            return False
        for i in range(768):
            if Int(self._bytes[i]) != 255-i%256:
                return False
        return True

    def project_rgba[invert: Bool](self, mut data: List[UInt8]) raises:
        """Screen tiles are byte-ordered RGBA. Tables start with blue."""
        if len(data)%4:
            raise Error("Incomplete effect pixel")
        if not self.active():
            return
        if len(self._bytes) != 768:
            raise Error("Incomplete channel map")
        var end = len(data)//16*16
        var lut = self._bytes.unsafe_ptr()
        for i in range(0,end,16):
            var raw = data.unsafe_ptr().unsafe_load[width=16](i)
            var result = raw
            comptime if invert:
                # Leave alpha and the RGB of fully transparent pixels untouched.
                var alpha = SIMD[DType.uint8,16](0)
                comptime for p in range(4):
                    comptime for c in range(3):
                        alpha[p*4+c] = raw[p*4+3]
                result = alpha.eq(0).select(raw,~raw)
            else:
                comptime for p in range(4):
                    if raw[p*4+3]:
                        comptime for c in range(3):
                            # Each byte indexes exactly one 256-entry channel.
                            var idx = (2-c)*256+Int(raw[p*4+c])
                            result[p*4+c] = lut.unsafe_load[width=1](idx)
            data.unsafe_ptr().unsafe_store[width=16](i,result)
        for i in range(end,len(data),4):
            if data[i+3]:
                comptime for c in range(3):
                    data[i+c] = self._bytes[(2-c)*256+Int(data[i+c])]


struct RGBTable(Movable):
    """A full-strength adjustment using the same tile kernel as layer effects."""
    var _map: _ChannelMap
    var _invert: Bool

    def __init__(out self, curve: List[Int]) raises:
        if len(curve) != 256 and len(curve) != 768:
            raise Error("Expected one or three RGB tables")
        self._map = _ChannelMap()
        self._map._bytes.reserve(768)
        for i in range(768):
            var value = curve[i%len(curve)]
            if not 0 <= value <= 255:
                raise Error("Invalid RGB table entry")
            self._map._bytes.append(UInt8(value))
        self._invert = self._map.is_inversion()

    def apply(self, mut data: List[UInt8]) raises:
        if self._invert:
            self._map.project_rgba[True](data)
        else:
            self._map.project_rgba[False](data)


# The base allowance includes one channel map. Each cross-channel stage
# adds settings and a descriptor for any following map.
comptime STAGE_BYTES = 64
comptime MAP_BYTES = 768
comptime SOURCE_MAP_BYTES = MAP_BYTES+64  # map header and shared allocation
comptime MIXER_CONTROL_BYTES = 192
comptime TRANSFER_BYTES = 8192+128


@fieldwise_init
struct _Stage(Copyable, Movable):
    var kind: UInt8
    var upper: UInt8
    var amount: Int16
    var channel: UInt8
    var blend: PixelComposite
    var source: Optional[ArcPointer[_ChannelMap]]
    var following: _ChannelMap
    var mixer: Optional[ArcPointer[_MixerControls]]


def _splits_run(item: PixelEffect) -> Bool:
    if not item.enabled or not item.opacity:
        return False
    if item.kind == COLORIZE:
        return True
    # Non-normal blending can change even a neutral adjustment. The
    # four component modes also couple otherwise independent channels.
    if item.mode != BlendMode.NORMAL:
        return (item.kind == MIXER or cross_channel(item.kind)
                or item.mode == BlendMode.HUE or item.mode == BlendMode.SATURATION
                or item.mode == BlendMode.COLOR or item.mode == BlendMode.LUMINOSITY)
    if item.kind == MIXER:
        return not item.mixer().identity()
    return (cross_channel(item.kind)
            and (item.kind == THRESHOLD or item.amount != 0))


struct EffectTable(Copyable, Movable):
    """Fuse adjacent per-channel operations without crossing an RGB effect."""
    var _initial: _ChannelMap
    var _stages: List[_Stage]
    var _light: Optional[ArcPointer[LinearSRGB]]
    var _invert: Bool

    def __init__(out self):
        self._initial = _ChannelMap()
        self._invert = False
        self._stages = List[_Stage]()
        self._light = None

    def __init__(out self, stack: PixelEffects) raises:
        var count = 0
        self._light = None
        for item in stack._items:
            if _splits_run(item):
                count += 1
                if (item.kind == MIXER or item.gray_mode == GrayMode.LUMINANCE) and not self._light:
                    self._light = Optional(ArcPointer(LinearSRGB()))
        self._stages = List[_Stage](capacity=count)
        var start = 0
        while start < len(stack) and not _splits_run(stack._items[start]):
            start += 1
        self._initial = _ChannelMap(stack,0,start)
        self._invert = not count and self._initial.is_inversion()
        while start < len(stack):
            ref item = stack._items[start]
            var end = start+1
            while end < len(stack) and not _splits_run(stack._items[end]):
                end += 1
            var source = Optional[ArcPointer[_ChannelMap]](None)
            if item.kind != MIXER and not cross_channel(item.kind):
                source = Optional(ArcPointer(_ChannelMap(item)))
            self._stages.append(_Stage(UInt8(item.kind),UInt8(item.threshold.upper),Int16(item.amount),
                                       UInt8(item.gray_mode.value if item.kind == GRAYSCALE else item.threshold.channel),
                                       PixelComposite(item.mode,item.opacity),source^,
                                       _ChannelMap(stack,start+1,end),item._mixer))
            start = end

    def active(self) -> Bool:
        return self._initial.active() or len(self._stages) != 0

    def independent_channels(self) -> Bool:
        return not len(self._stages)

    def project_histogram(self, mut histogram: PixelHistogram) raises:
        """A per-channel table can act on the histogram after the scan."""
        if not self.independent_channels():
            raise Error("Combined RGB effects need individual samples")
        if self._initial.active():
            histogram.remap_bgr(self._initial._bytes)

    def extra_bytes(self) -> Int:
        var maps = Int(self._initial.active())
        var sources = 0
        for stage in self._stages:
            maps += Int(stage.following.active())
            sources += Int(Bool(stage.source))
        return (SOURCE_MAP_BYTES*sources+STAGE_BYTES*len(self._stages)+MAP_BYTES*max(0,maps-1)
                + (TRANSFER_BYTES if self._light else 0))

    def apply(self, color: UInt32) -> UInt32:
        if not len(self._stages):
            return self._initial.apply(color)
        if not (color & 255):
            return color
        var result = self._initial.apply(color)
        for stage in self._stages:
            var before = result
            if stage.mixer:
                result = stage.mixer.value()[].matrix.apply(self._light.value()[],result)
            elif Int(stage.kind) == GRAYSCALE:
                result = pixel_color.apply(GRAYSCALE,Int(stage.amount),result,
                                           gray_mode=GrayMode(Int(stage.channel)),light=self._light)
            elif Int(stage.kind) == COLORIZE:
                result = stage.source.value()[].tint(result)
            elif stage.source:
                result = stage.source.value()[].apply(result)
            else:
                var options = ThresholdOptions(Int(stage.upper),Int(stage.channel))
                result = pixel_color.apply(Int(stage.kind),Int(stage.amount),result,options)
            result = stage.blend.filter_rgb(before,result)
            result = stage.following.apply(result)
        return result

    def project_rgba(self, mut data: List[UInt8]) raises:
        if not len(self._stages):
            if self._invert:
                self._initial.project_rgba[True](data)
            else:
                self._initial.project_rgba[False](data)
            return
        if len(data)%4:
            raise Error("Incomplete effect pixel")
        for i in range(0,len(data),4):
            if data[i+3]:
                var color = UInt32(data[i+3])
                comptime for c in range(3):
                    color |= UInt32(data[i+c]) << UInt32(24-8*c)
                var result = self.apply(color)
                comptime for c in range(3):
                    data[i+c] = UInt8((result >> UInt32(24-8*c)) & 255)


# Conservatively reserve the maximum parameter list and table, plus headers.
# Count each retained reference even when a duplicate shares its allocation.
comptime EFFECT_BYTES = 1280
comptime CONTROL_BYTES = 416


struct _Stored(ImplicitlyCopyable, Equatable):
    """Freeze validated settings within the original eight-entry memory budget."""
    var kind: UInt8
    var enabled: Bool
    var first: Int16
    var second: Int16
    var opacity: UInt8
    var mode: UInt8
    var controls: Optional[ArcPointer[_ToneControls]]
    var mixer: Optional[ArcPointer[_MixerControls]]

    def __init__(out self, item: PixelEffect):
        self.kind = UInt8(item.kind)
        self.enabled = item.enabled
        self.first = Int16(item.temperature.original if item.kind == TEMPERATURE else item.amount)
        self.second = Int16(item.temperature.intended if item.kind == TEMPERATURE else item.black)
        if item.kind == COLORIZE:
            # Retain all three settings in the same two signed 16-bit slots.
            self.first = Int16(item.colorize.hue)
            self.second = Int16(item.colorize.saturation*256+item.colorize.lightness+100)
        if item.kind == GRAYSCALE:
            self.second = Int16(item.gray_mode.value)
        if item.kind == THRESHOLD:
            self.second = Int16(item.threshold.channel*256+item.threshold.upper)
        self.opacity = UInt8(item.opacity)
        self.mode = UInt8(item.mode.value)
        self.controls = item._tones
        self.mixer = item._mixer

    def effect(self) -> PixelEffect:
        if Int(self.kind) == TEMPERATURE:
            var k = PixelTemperature(Int(self.first),Int(self.second))
            return PixelEffect(TEMPERATURE,0,temperature=k,enabled=self.enabled,
                               opacity=Int(self.opacity),mode=BlendMode(Int(self.mode)))
        if Int(self.kind) == COLORIZE:
            var tint = PixelColorize(Int(self.first),Int(self.second)//256,Int(self.second)%256-100)
            return PixelEffect(COLORIZE,0,enabled=self.enabled,opacity=Int(self.opacity),
                               mode=BlendMode(Int(self.mode)),colorize=tint)
        if Int(self.kind) == GRAYSCALE:
            return PixelEffect(GRAYSCALE,Int(self.first),enabled=self.enabled,opacity=Int(self.opacity),
                               mode=BlendMode(Int(self.mode)),gray_mode=GrayMode(Int(self.second)))
        if Int(self.kind) == THRESHOLD:
            var options = ThresholdOptions(Int(self.second)%256,Int(self.second)//256)
            return PixelEffect(THRESHOLD,Int(self.first),enabled=self.enabled,opacity=Int(self.opacity),
                               mode=BlendMode(Int(self.mode)),threshold=options)
        var item = PixelEffect(Int(self.kind),Int(self.first),Int(self.second),enabled=self.enabled)
        item.opacity = Int(self.opacity)
        item.mode = BlendMode(Int(self.mode))
        item._tones = self.controls
        item._mixer = self.mixer
        return item

    def __eq__(self, other: Self) -> Bool:
        return self.effect() == other.effect()


@fieldwise_init
struct _Compiled(Movable):
    var stack: List[_Stored]
    var table: EffectTable
    var extra: Int
    var tones: Bool


struct LayerEffects(ImplicitlyCopyable, Equatable, Sized):
    """Share a frozen stack between duplicates, transforms and history."""
    var _data: Optional[ArcPointer[_Compiled]]

    def __init__(out self):
        self._data = None

    def __init__(out self, stack: PixelEffects) raises:
        self._data = None
        if len(stack):
            var controls = 0
            var entries = List[_Stored](capacity=len(stack))
            for item in stack._items:
                entries.append(_Stored(item))
                if item._tones:
                    controls += CONTROL_BYTES
                elif item._mixer:
                    controls += MIXER_CONTROL_BYTES
            var table = EffectTable(stack)
            var extra = controls+table.extra_bytes()
            self._data = Optional(ArcPointer(_Compiled(entries^,table^,extra,controls > 0)))

    def __len__(self) -> Int:
        return len(self._data.value()[].stack) if self._data else 0

    def recipe(self) -> PixelEffects:
        var result = PixelEffects()
        if self._data:
            for entry in self._data.value()[].stack:
                result._items.append(entry.effect())
        return result^

    def __eq__(self, other: Self) -> Bool:
        if not self._data or not other._data:
            return Bool(self._data) == Bool(other._data)
        return self._data.value()[].stack == other._data.value()[].stack

    def payload_bytes(self) -> Int:
        return EFFECT_BYTES+self._data.value()[].extra if self._data else 0

    def has_tones(self) -> Bool:
        """Use a variable-length recipe for Levels, Curves or Channel Mixer."""
        return self._data and self._data.value()[].tones

    def needs_variable_recipe(self) -> Bool:
        if self.has_tones():
            return True
        if self._data:
            for entry in self._data.value()[].stack:
                if (Int(entry.kind) == POSTERIZE or Int(entry.kind) == COLORIZE
                        or (Int(entry.kind) == GRAYSCALE and entry.second != 0)
                        or (Int(entry.kind) == THRESHOLD and entry.second != 255)
                        or Int(entry.opacity) != FULL_OPACITY
                        or Int(entry.mode) != BlendMode.NORMAL.value):
                    return True
        return False

    def active(self) -> Bool:
        return self._data and self._data.value()[].table.active()

    def apply(self, color: UInt32) -> UInt32:
        if self._data:
            return self._data.value()[].table.apply(color)
        return color

    def project_rgba(self, mut data: List[UInt8]) raises:
        if self._data:
            self._data.value()[].table.project_rgba(data)

    def project_span(self, n: Int, mut colors: List[UInt32]) raises:
        if not 0 <= n <= len(colors):
            raise Error("Invalid layer effect span")
        if self.active():
            ref table = self._data.value()[].table
            for i in range(n):
                colors[i] = table.apply(colors[i])
