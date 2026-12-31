"""Editable, alpha-preserving layer effects on straight RGBA8 pixels.

Entries run bottom to top. Compile independent channel curves once at edit
time, preserving the rounding of each step. No preview-sized image or
per-pixel traversal of the effect list is needed.
"""
from std.memory import ArcPointer
from std.collections import Optional
from std.math import pow
from .srgb import linear_srgb, srgb_byte
from .pixel_levels import PixelLevels, CHANNELS
from .pixel_curves import PixelCurves
from .pixel_temperature import PixelTemperature


comptime MAX_EFFECTS = 8
comptime BRIGHTNESS = 0
comptime CONTRAST = 1
comptime NEGATIVE = 3
comptime LEVELS = 10
comptime CURVES = 11
comptime EXPOSURE = 12
comptime TEMPERATURE = 14
comptime STOP = 100
comptime MAX_EXPOSURE = 10*STOP
comptime BLACK_SCALE = 1000
comptime BLACK_LIMIT = BLACK_SCALE//10


@fieldwise_init
struct _ToneControls(Movable):
    """Only Levels and Curves need a larger, shared set of controls."""
    var levels: PixelLevels
    var curves: PixelCurves


struct PixelEffect(ImplicitlyCopyable, Equatable):
    var kind: Int
    var amount: Int
    var black: Int
    var temperature: PixelTemperature
    var enabled: Bool
    var _tones: Optional[ArcPointer[_ToneControls]]

    def __init__(out self, kind: Int, amount: Int, black: Int = 0,
                 temperature: PixelTemperature = PixelTemperature(), enabled: Bool = True):
        self.kind = kind
        self.amount = amount
        self.black = black
        self.temperature = temperature
        self.enabled = enabled
        self._tones = None

    def __init__(out self, levels: PixelLevels, enabled: Bool = True):
        self = Self(LEVELS,0,enabled=enabled)
        self._tones = Optional(ArcPointer(_ToneControls(levels,PixelCurves())))

    def __init__(out self, curves: PixelCurves, enabled: Bool = True):
        self = Self(CURVES,0,enabled=enabled)
        self._tones = Optional(ArcPointer(_ToneControls(PixelLevels(),curves)))

    def levels(self) -> PixelLevels:
        return self._tones.value()[].levels if self._tones else PixelLevels()

    def curves(self) -> PixelCurves:
        return self._tones.value()[].curves if self._tones else PixelCurves()

    def __eq__(self, other: Self) -> Bool:
        if (self.kind != other.kind or self.amount != other.amount or self.black != other.black
                or self.temperature != other.temperature or self.enabled != other.enabled
                or Bool(self._tones) != Bool(other._tones)):
            return False
        return not self._tones or (self.levels() == other.levels() and self.curves() == other.curves())

    def valid(self) -> Bool:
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
        if self.kind == NEGATIVE:
            return 0 <= self.amount <= 100
        return (self.kind == BRIGHTNESS or self.kind == CONTRAST) and -100 <= self.amount <= 100

    def append_curves(self, mut table: List[Int]) raises:
        """Share exact transfer functions with immediate adjustments."""
        if not self.valid():
            raise Error("Invalid layer effect")
        if self.kind == LEVELS:
            self.levels().append_curves(table)
        elif self.kind == CURVES:
            self.curves().append_curves(table)
        elif self.kind == TEMPERATURE:
            self.temperature.append_curves(table)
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


struct EffectTable(Copyable, Movable):
    """At most 768 bytes per current plane. Empty for a net identity."""
    var _bytes: List[UInt8]

    def __init__(out self):
        self._bytes = List[UInt8]()

    def __init__(out self, stack: PixelEffects) raises:
        self._bytes = List[UInt8]()
        if not len(stack):
            return
        var values = List[UInt8](capacity=768)
        for i in range(768):
            values.append(UInt8(i%256))
        var curve = List[Int](capacity=768)
        for item in stack._items:
            if not item.enabled:
                continue
            curve.clear()
            item.append_curves(curve)
            for i in range(768):
                var start = (i//256)*256 if len(curve) == 768 else 0
                values[i] = UInt8(curve[start+Int(values[i])])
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

    def project_rgba(self, mut data: List[UInt8]) raises:
        """Screen tiles are byte-ordered RGBA. Tables start with blue."""
        if len(data)%4:
            raise Error("Incomplete effect pixel")
        if not self.active():
            return
        for i in range(0,len(data),4):
            if data[i+3]:
                comptime for c in range(3):
                    data[i+c] = self._bytes[(2-c)*256+Int(data[i+c])]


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
    var controls: Optional[ArcPointer[_ToneControls]]

    def __init__(out self, item: PixelEffect):
        self.kind = UInt8(item.kind)
        self.enabled = item.enabled
        self.first = Int16(item.temperature.original if item.kind == TEMPERATURE else item.amount)
        self.second = Int16(item.temperature.intended if item.kind == TEMPERATURE else item.black)
        self.controls = item._tones

    def effect(self) -> PixelEffect:
        if Int(self.kind) == TEMPERATURE:
            var k = PixelTemperature(Int(self.first),Int(self.second))
            return PixelEffect(TEMPERATURE,0,temperature=k,enabled=self.enabled)
        var item = PixelEffect(Int(self.kind),Int(self.first),Int(self.second),enabled=self.enabled)
        item._tones = self.controls
        return item

    def __eq__(self, other: Self) -> Bool:
        return self.effect() == other.effect()


@fieldwise_init
struct _Compiled(Movable):
    var stack: List[_Stored]
    var table: EffectTable
    var controls: Int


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
                controls += Int(Bool(item._tones))
            self._data = Optional(ArcPointer(_Compiled(entries^,EffectTable(stack),controls)))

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
        return EFFECT_BYTES+CONTROL_BYTES*self._data.value()[].controls if self._data else 0

    def has_tones(self) -> Bool:
        return self._data and self._data.value()[].controls > 0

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
