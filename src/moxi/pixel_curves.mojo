"""Interactive curves for encoded 8-bit color. Sample once per preview."""
from std.utils import StaticTuple
from .pixel_levels import RGB, RED, GREEN, BLUE, CHANNELS


comptime MAX_POINTS = 17


struct ToneCurve(ImplicitlyCopyable, Sized, Equatable):
    """Ordered control points, always including inputs 0 and 255."""
    var smooth: Bool
    # One bit per interior index (1..15), kept when smoothing is off.
    var _corners: UInt16
    var _count: Int
    var _inputs: StaticTuple[UInt8,MAX_POINTS]
    var _outputs: StaticTuple[UInt8,MAX_POINTS]

    def __init__(out self):
        self.smooth = True
        self._corners = 0
        self._count = 2
        self._inputs = StaticTuple[UInt8,MAX_POINTS](0)
        self._outputs = StaticTuple[UInt8,MAX_POINTS](0)
        self._inputs[1] = 255
        self._outputs[1] = 255

    def __len__(self) -> Int:
        return self._count

    def __eq__(self, other: Self) -> Bool:
        # Deleted points can leave different unused bytes in identical curves.
        if self.smooth != other.smooth or self._corners != other._corners or len(self) != len(other):
            return False
        for i in range(len(self)):
            if self.x(i) != other.x(i) or self.y(i) != other.y(i):
                return False
        return True

    def x(self, i: Int) -> Int:
        assert 0 <= i < len(self)
        return Int(self._inputs[i])

    def y(self, i: Int) -> Int:
        assert 0 <= i < len(self)
        return Int(self._outputs[i])

    def corner(self, i: Int) -> Bool:
        return 0 < i < len(self)-1 and (self._corners & UInt16(1 << i)) != 0

    def toggle_corner(mut self, i: Int) -> Bool:
        if not 0 < i < len(self)-1:
            return False
        self._corners ^= UInt16(1 << i)
        return True

    def add(mut self, x: Int, y: Int) -> Int:
        """Return the new index or -1 without modifying an occupied input."""
        if len(self) == MAX_POINTS or not 0 < x < 255 or not 0 <= y <= 255:
            return -1
        var i = 1
        while self.x(i) < x:
            i += 1
        if self.x(i) == x:
            return -1
        for j in range(len(self),i,-1):
            self._inputs[j] = self._inputs[j-1]
            self._outputs[j] = self._outputs[j-1]
        var low = UInt16((1 << i)-1)
        self._corners = (self._corners & low) | ((self._corners & ~low) << 1)
        self._inputs[i] = UInt8(x)
        self._outputs[i] = UInt8(y)
        self._count += 1
        return i

    def remove(mut self, i: Int) -> Bool:
        if not 0 < i < len(self)-1:
            return False
        for j in range(i,len(self)-1):
            self._inputs[j] = self._inputs[j+1]
            self._outputs[j] = self._outputs[j+1]
        var low = UInt16((1 << i)-1)
        self._corners = (self._corners & low) | ((self._corners >> 1) & ~low)
        self._count -= 1
        return True

    def drag(mut self, i: Int, x: Int, y: Int) -> Bool:
        """Constrain a dragged point to its neighbors. Endpoints move vertically."""
        if not 0 <= i < len(self):
            return False
        var u = self.x(i)
        var v = max(0,min(255,y))
        if 0 < i < len(self)-1:
            u = max(self.x(i-1)+1,min(self.x(i+1)-1,x))
        if u == self.x(i) and v == self.y(i):
            return False
        self._inputs[i] = UInt8(u)
        self._outputs[i] = UInt8(v)
        return True

    def _slope(self, i: Int) -> Float64:
        return Float64(self.y(i+1)-self.y(i))/Float64(self.x(i+1)-self.x(i))

    def _tangent(self, i: Int) -> Float64:
        if i == 0:
            return self._slope(0)
        if i == len(self)-1:
            return self._slope(i-1)
        var a = self._slope(i-1)
        var b = self._slope(i)
        # Flatten extrema. The harmonic mean has the sign of each slope
        # and at most twice its magnitude, avoiding overshoot on steep spans.
        return 2*a*b/(a+b) if a*b > 0 else 0

    def map(self, sample: Float64) -> Float64:
        if sample <= 0:
            return Float64(self.y(0))
        if sample >= 255:
            return Float64(self.y(len(self)-1))
        var i = 0
        while Float64(self.x(i+1)) < sample:
            i += 1
        var width = Float64(self.x(i+1)-self.x(i))
        var t = (sample-Float64(self.x(i)))/width
        var a = Float64(self.y(i))
        var b = Float64(self.y(i+1))
        if not self.smooth or len(self) == 2:
            return a+t*(b-a)
        # Each side of a corner follows its own secant. Adjacent corners
        # give an exactly straight segment. Other spans keep their tangents.
        var left = self.corner(i)
        var right = self.corner(i+1)
        if (left or i == 0) and (right or i+2 == len(self)):
            return a+t*(b-a)
        var m = b-a if left else self._tangent(i)*width
        var n = b-a if right else self._tangent(i+1)*width
        # Cubic Hermite interpolation in local coordinates.
        return a+(b-a)*t*t*(3-2*t)+t*(1-t)*((1-t)*m-t*n)


struct PixelCurves(ImplicitlyCopyable, Equatable):
    var rgb: ToneCurve
    var red: ToneCurve
    var green: ToneCurve
    var blue: ToneCurve

    def __init__(out self):
        self.rgb = ToneCurve()
        self.red = ToneCurve()
        self.green = ToneCurve()
        self.blue = ToneCurve()

    def __getitem__(self, channel: Int) -> ToneCurve:
        assert 0 <= channel < CHANNELS
        if channel == RED:
            return self.red
        if channel == GREEN:
            return self.green
        if channel == BLUE:
            return self.blue
        return self.rgb

    def __setitem__(mut self, channel: Int, curve: ToneCurve):
        assert 0 <= channel < CHANNELS
        if channel == RED:
            self.red = curve
        elif channel == GREEN:
            self.green = curve
        elif channel == BLUE:
            self.blue = curve
        else:
            self.rgb = curve

    def pick(mut self, channel: Int, rgba: UInt32) -> Int:
        """Select or insert a point at the sampled input. Failure leaves the curve intact."""
        if not 0 <= channel < CHANNELS or (rgba & 255) == 0:
            return -1
        var r = Int(rgba >> 24)
        var g = Int((rgba >> 16) & 255)
        var b = Int((rgba >> 8) & 255)
        var x = r if channel == RED else g if channel == GREEN else b
        if channel == RGB:
            # The master sees the brightest component after per-channel
            # mapping. Snap that input to the nearest editable byte.
            var peak = max(self.red.map(Float64(r)),max(self.green.map(Float64(g)),self.blue.map(Float64(b))))
            x = Int(peak+0.5+1e-9)
        var curve = self[channel]
        for i in range(len(curve)):
            if curve.x(i) == x:
                return i
        var index = curve.add(x,Int(curve.map(Float64(x))+0.5+1e-9))
        if index >= 0:
            self[channel] = curve
        return index

    def append_curves(self, mut table: List[Int]):
        """As with Levels, compose the individual channels before master RGB."""
        for c in range(3):
            for value in range(256):
                var mapped = self[BLUE-c].map(Float64(value))
                # Keep exact half steps stable across fused and scalar arithmetic.
                table.append(Int(self.rgb.map(mapped)+0.5+1e-9))
