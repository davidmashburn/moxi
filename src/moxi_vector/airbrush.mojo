"""Schedule spray by elapsed time, independent of the number of redraws."""
from moxi.pixel_flow import MAX_FLOW, NO_BUILDUP


comptime MOTION_ONLY = 0
comptime MAX_RATE = 60
comptime DEFAULT_RATE = 20
comptime DEFAULT_SPACING = 10  # percent of diameter while spraying
comptime _SECOND = UInt64(1_000_000_000)
comptime _MAX_TICKS = UInt64(4)


struct Airbrush(ImplicitlyCopyable):
    var flow: Int
    var rate: Int

    def __init__(out self, flow: Int = NO_BUILDUP, rate: Int = DEFAULT_RATE):
        self.flow = flow
        self.rate = rate

    def active(self) -> Bool:
        return self.flow != NO_BUILDUP

    def timed(self) -> Bool:
        return self.active() and self.rate != MOTION_ONLY

    def valid(self) -> Bool:
        return NO_BUILDUP <= self.flow <= MAX_FLOW and MOTION_ONLY <= self.rate <= MAX_RATE


struct SprayClock(ImplicitlyCopyable):
    var _last: UInt64
    var _anchor: UInt64
    var _phase: UInt64

    def __init__(out self):
        self._anchor = 0
        self._last = 0
        self._phase = 0

    def start(mut self, now: UInt64):
        self._anchor = now
        self._last = now
        self._phase = 0

    def advance(mut self, now: UInt64, rate: Int, hold: Bool = False) -> Tuple[Int,Float64,Float64]:
        """Return count, first fraction and stride within this segment.

        Carry fractional ticks exactly. After a stall keep only the newest
        impressions. Ignore stale timestamps without moving the clock back.
        """
        # A frame can consume a tick at the last known position. Only
        # actual input samples change the interpolation interval for
        # future ticks, including frames that did not emit anything.
        if not 1 <= rate <= MAX_RATE:
            return 0,0,0
        var anchor = self._anchor
        if not hold:
            self._anchor = max(self._anchor,now)
        if now <= self._last:
            return 0,0,0
        var elapsed = now-self._last
        self._last = now
        # Whole seconds contribute integer ticks. Limit before multiplying
        # to keep even a maximum-width clock jump in range.
        var scaled = min(elapsed,_SECOND*_MAX_TICKS+elapsed%_SECOND)*UInt64(rate)
        var total = self._phase+scaled
        self._phase = total%_SECOND
        var count = min(_MAX_TICKS,total//_SECOND)
        if count == 0:
            return 0,0,0
        var span = Float64(now-anchor)*Float64(rate)
        var first = 1-Float64(self._phase+(count-1)*_SECOND)/span
        return Int(count),first,Float64(_SECOND)/span
