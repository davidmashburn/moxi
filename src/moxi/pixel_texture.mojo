"""Layer-anchored procedural or sampled brush coverage."""
from .pixel_pattern import PixelPattern
from .pixel_stamp import SampledTip, sampled_weight


comptime SOLID = 0
comptime GRAIN = 1
comptime WEAVE = 2
comptime DOTS = 3
comptime ALPHA = 4
comptime DARKNESS = 5
comptime MAX_SHIFT = 3


def _grain(x: Int, y: Int) -> Int:
    # Mix two nonnegative layer coordinates into a repeatable byte.
    # Mask before multiplying to stay in signed range on every host.
    var seed = (x*73856093) ^ (y*19349663)
    var value = ((seed ^ (seed >> 16)) & 0x7FFFFFFF)*0x45D9F3B
    return ((value >> 16) ^ (value >> 32)) & 255


def _weave(x: Int, y: Int) -> Int:
    # Alternate which four-pixel thread passes over the other one.
    var thread = x if ((x ^ y) & 4) else y
    var across = thread & 3
    return 255 if across == 1 else 196 if across == 2 else 96 if across == 0 else 32


def _dots(x: Int, y: Int) -> Int:
    # Stagger alternate rows by half a cell, then soften the rim.
    var dx = 2*((x+((y >> 1) & 4)) & 7)-7
    var dy = 2*(y & 7)-7
    return max(0,min(255,(44-dx*dx-dy*dy)*16))


struct PixelTexture(ImplicitlyCopyable):
    var kind: Int
    var depth: Int
    var shift: Int
    var pattern: PixelPattern
    var tip: SampledTip

    def __init__(out self, kind: Int = SOLID, depth: Int = 100, shift: Int = 0,
                 pattern: PixelPattern = PixelPattern()):
        self.kind = kind
        self.depth = depth
        self.shift = shift
        self.pattern = pattern
        self.tip = SampledTip()

    def set_stamp(mut self, enabled: Bool, colored: Bool = False):
        """Freeze current coverage for the tip, independent of texture scale and depth."""
        if enabled and (self.kind == ALPHA or self.kind == DARKNESS):
            self.tip = SampledTip(self.pattern,self.kind == DARKNESS,colored)
        else:
            self.tip = SampledTip()

    def valid(self) -> Bool:
        if self.tip.active() and (self.kind < ALPHA or self.tip.darkness() != (self.kind == DARKNESS)):
            return False
        return (SOLID <= self.kind <= DARKNESS and 0 <= self.depth <= 100
                and 0 <= self.shift <= MAX_SHIFT and (self.kind <= DOTS or self.pattern.active()))

    def active(self) -> Bool:
        return self.tip.active() or (self.kind != SOLID and self.depth > 0)

    def apply(self, x: Int, y: Int, coverage: UInt8) -> UInt8:
        """Scale an edge weight before selection and stroke accumulation."""
        if self.tip.active() or not self.active():
            return coverage
        var u = x >> self.shift
        var v = y >> self.shift
        var sample: Int
        if self.kind == ALPHA or self.kind == DARKNESS:
            var pixel = self.pattern.sample(u,v)
            sample = sampled_weight(pixel,self.kind == DARKNESS)
        else:
            sample = _grain(u,v) if self.kind == GRAIN else _weave(u,v) if self.kind == WEAVE else _dots(u,v)
        var weight = 25500-(255-sample)*self.depth
        return UInt8((Int(coverage)*weight+12750)//25500)
