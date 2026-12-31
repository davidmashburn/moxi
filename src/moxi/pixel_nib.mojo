"""A single round or elliptical brush mark in layer coordinates."""
from std.math import isfinite, sqrt


comptime MIN_ASPECT = 0.2


struct PixelNib(ImplicitlyCopyable):
    """Unit vector along the major axis and minor/major diameter ratio."""
    var x: Float64
    var y: Float64
    var aspect: Float64

    def __init__(out self, x: Float64 = 1, y: Float64 = 0, aspect: Float64 = 1):
        self.x = x
        self.y = y
        self.aspect = aspect

    def valid(self) -> Bool:
        return (isfinite(self.x) and isfinite(self.y) and abs(self.x) <= 1.000001
                and abs(self.y) <= 1.000001 and abs(self.x*self.x+self.y*self.y-1) <= 1e-6
                and self.aspect >= MIN_ASPECT and self.aspect <= 1)

    def stretch(self, radius: Float64) -> Float64:
        """Squared scale adjustment perpendicular to the axis.

        The short diameter stays at least one pixel as pressure falls.
        Compute the adjustment once per impression, outside the pixel loop.
        """
        if self.aspect == 1:
            return 0
        var scale = radius/max(0.5,radius*self.aspect)
        return scale*scale-1

    def inset(self, x: Float64, y: Float64, radius: Float64, stretch: Float64) -> Float64:
        var across = self.x*y-self.y*x
        return radius-sqrt(x*x+y*y+stretch*across*across)
