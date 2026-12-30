"""Input distribution of the visible, selected portion of a pixel layer."""
from std.collections import List
from .pixel_levels import RGB, RED, CHANNELS


comptime BINS = 256
comptime OPAQUE = 255*255


struct PixelHistogram(Movable):
    """One unit is 1/65025 of a fully selected, opaque pixel.

    Accumulating alpha * coverage avoids rounding away faint edges. A single
    bin can overflow 32 bits with just 66,052 pixels. Even the pooled RGB
    sum for a full million-square layer fits in 64 bits.
    """
    var _bins: List[UInt64]
    var ready: Bool

    def __init__(out self):
        self._bins = List[UInt64]()
        self.ready = False

    def start(mut self):
        self._bins = List[UInt64](length=(CHANNELS-1)*BINS,fill=0)
        self.ready = False

    @always_inline
    def count(mut self, sample: UInt32, coverage: Int):
        assert 0 <= coverage <= 255
        var weight = UInt64(coverage*Int(sample & 255))
        self._bins[Int(sample >> 24)] += weight
        self._bins[BINS+Int((sample >> 16) & 255)] += weight
        self._bins[2*BINS+Int((sample >> 8) & 255)] += weight

    def weight(self, channel: Int, input: Int) -> UInt64:
        """The master curve sees each RGB component, not just luminance."""
        assert RGB <= channel < CHANNELS and 0 <= input < BINS
        if not self.ready:
            return 0
        if channel == RGB:
            return self._bins[input]+self._bins[BINS+input]+self._bins[2*BINS+input]
        return self._bins[(channel-RED)*BINS+input]

    def span(self, channel: Int) -> Tuple[Int,Int,UInt64]:
        """First and last occupied bins and peak weight, or (-1, -1, 0)."""
        var low = -1
        var high = -1
        var peak = UInt64(0)
        if self.ready:
            for i in range(BINS):
                var w = self.weight(channel,i)
                if w:
                    if low < 0:
                        low = i
                    high = i
                    peak = max(peak,w)
        return low,high,peak
