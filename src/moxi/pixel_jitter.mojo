"""Repeatable displacement in layer pixels, once per stamp before symmetry."""
from std.math import cos, pi, sin, sqrt


comptime MAX_JITTER = 200  # percent of nominal brush diameter
comptime _MASK = UInt64(0xFFFFFFFF)


struct BrushJitter(ImplicitlyCopyable):
    var amount: Int
    var _state: UInt64

    def __init__(out self, amount: Int = 0, seed: UInt32 = 0):
        self.amount = amount
        self._state = UInt64(seed)

    def active(self) -> Bool:
        return self.amount != 0

    def valid(self) -> Bool:
        return 0 <= self.amount <= MAX_JITTER

    def stroke(mut self) -> Self:
        """Keep the gesture sequence independent of the number of marks per stroke."""
        var settings = self
        if self.active():
            self._state = (self._state+0x9E3779B9) & _MASK
        return settings

    def _unit(mut self) -> Float64:
        # Use the high 24 bits of a 32-bit linear congruential sequence.
        self._state = (1664525*self._state+1013904223) & _MASK
        return Float64(self._state >> 8)/16777216

    def offset(mut self, diameter: Float64) -> Tuple[Float64,Float64]:
        if not self.active():
            return 0,0
        # Sample area uniformly without an unbounded rejection loop.
        var radius = sqrt(self._unit())*diameter*Float64(self.amount)/100
        var angle = self._unit()*(2*pi)
        return radius*cos(angle),radius*sin(angle)
