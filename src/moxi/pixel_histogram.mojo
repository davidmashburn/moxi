"""Input distribution of the visible, selected portion of a pixel layer."""
from std.collections import List
from .pixel_levels import RGB, RED, CHANNELS, PixelLevels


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

    def count_rgba(mut self, data: List[UInt8], offset: Int, pixels: Int) raises:
        """Accumulate a full-coverage RGBA span without packing or copying it."""
        if (len(self._bins) != (CHANNELS-1)*BINS or not 0 <= offset <= len(data)
                or not 0 <= pixels <= (len(data)-offset)//4):
            raise Error("Expected histogram storage and a complete pixel span")
        # The span check covers each RGBA load. A byte offset into each
        # channel's 256 counters is always in bounds. Neither list grows.
        var bins = self._bins.unsafe_ptr()
        var source = data.unsafe_ptr()
        for i in range(offset,offset+pixels*4,4):
            var rgba = source.unsafe_load[width=4](i)
            if rgba[3]:
                var weight = UInt64(rgba[3])*255
                comptime for c in range(3):
                    var k = c*BINS+Int(rgba[c])
                    bins.unsafe_store(k,bins.unsafe_load(k)+weight)

    def remap_bgr(mut self, table: List[UInt8]) raises:
        """Redistribute complete bin weights through independent B, G, R lookups."""
        if len(self._bins) != 3*BINS or len(table) != 3*BINS:
            raise Error("Expected histogram storage and three channel maps")
        # A many-to-one curve adds all source weights to the same bin.
        # Reuse one channel of scratch even for very large layers.
        var sums = List[UInt64](length=BINS,fill=0)
        for c in range(3):
            var start = c*BINS
            var lookup = (2-c)*BINS
            for i in range(BINS):
                sums[Int(table[lookup+i])] += self._bins[start+i]
            for i in range(BINS):
                self._bins[start+i] = sums[i]
                sums[i] = 0

    def weight(self, channel: Int, input: Int) -> UInt64:
        """The master curve sees each RGB component, not just luminance."""
        assert RGB <= channel < CHANNELS and 0 <= input < BINS
        if not self.ready:
            return 0
        if channel == RGB:
            return self._bins[input]+self._bins[BINS+input]+self._bins[2*BINS+input]
        return self._bins[(channel-RED)*BINS+input]

    def equalize(self, strength: Int, mut table: List[Int]) raises:
        """Build the three cumulative transfer curves in packed B, G, R order."""
        if not self.ready or not 0 <= strength <= 100:
            raise Error("Expected a complete histogram and a percentage")
        table.clear()
        var total = UInt64(0)
        for i in range(BINS):
            total += self._bins[i]
        if not total:
            return
        for channel in range(CHANNELS-1,RED-1,-1):
            var mass = UInt64(0)
            for i in range(BINS):
                mass += self.weight(channel,i)
                # Even 2^40 pixels times 65,025 times 255.5 fits UInt64.
                var value = Int((mass*255+total//2)//total)
                table.append((i*(100-strength)+value*strength+50)//100)

    def balance(self, mut spec: PixelLevels) -> Bool:
        """Stretch each channel independently, skipping at most 0.05% per tail.

        Derive endpoints from original alpha * selection weights. Compare
        integer mass to a floor so even tiny contributions count. Keep
        manual output limits, gamma and the master curve intact.
        """
        if not self.ready:
            return False
        var total = UInt64(0)
        for i in range(BINS):
            total += self._bins[i]
        if not total:
            return False
        # Every channel gets the same weight from each pixel.
        var budget = total // 2000
        var changed = False
        for channel in range(RED,CHANNELS):
            var base = (channel-RED)*BINS
            var low = 0
            var high = BINS-1
            var left = budget
            while self._bins[base+low] <= left:
                left -= self._bins[base+low]
                low += 1
            var right = budget
            while self._bins[base+high] <= right:
                right -= self._bins[base+high]
                high -= 1
            var curve = spec[channel]
            if low < high and (curve.black != low or curve.white != high):
                curve.black = low
                curve.white = high
                spec[channel] = curve
                changed = True
        return changed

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
