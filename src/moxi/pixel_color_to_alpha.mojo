"""Remove a background color from straight sRGB pixels, including soft edges."""


struct ColorToAlpha(ImplicitlyCopyable, Equatable):
    var color: UInt32
    var transparent: Int
    var opaque: Int

    def __init__(out self, color: UInt32 = 0xFFFFFFFF, transparent: Int = 0, opaque: Int = 255):
        self.color = color | 255
        self.transparent = transparent
        self.opaque = opaque

    def valid(self) -> Bool:
        return (self.color & 255) == 255 and 0 <= self.transparent < self.opaque <= 255

    def default_endpoint(self) -> Bool:
        return (not self.transparent and self.opaque == 255
                and (self.color == 0xFFFFFFFF or self.color == 255))

    @always_inline
    def _endpoint(self, source: UInt32) -> UInt32:
        # White and black have one common denominator (255). Subtract
        # the smallest channel for white, or keep the black origin.
        var r = source >> 24
        var g = (source >> 16) & 255
        var b = (source >> 8) & 255
        var white = self.color == 0xFFFFFFFF
        var start = min(r,min(g,b)) if white else UInt32(0)
        var distance = 255-start if white else max(r,max(g,b))
        if distance == 255:
            return source
        var result = ((source & 255)*distance+127)//255
        if not result:
            return source & 0xFFFFFF00
        if r == g and g == b:
            return result if white else result | 0xFFFFFF00
        comptime for c in range(3):
            var shift = UInt32(8+8*c)
            var value = (source >> shift) & 255
            result |= (((value-start)*255+distance//2)//distance) << shift
        return result

    def apply_endpoint_row(self, mut row: List[UInt32], width: Int) -> Bool:
        """Full coverage only. Match the scalar result including hidden RGB."""
        debug_assert(self.default_endpoint(), "Expected white or black at default thresholds")
        var changed = False
        for i in range(width):
            var old = row[i]
            row[i] = self._endpoint(old)
            changed = changed or row[i] != old
        return changed

    def apply(self, source: UInt32, weight: Int) -> UInt32:
        """Remove as much background as possible without clipping at defaults.

        For each channel, divide distance from the background by the
        distance to the corresponding black or white endpoint. The largest
        ratio is the smallest opacity that keeps every channel in gamut.
        The thresholds move the start and cap of each distance ramp.
        """
        debug_assert(self.valid() and 0 <= weight <= 255, "Invalid color removal")
        var alpha = Int(source & 255)
        if not alpha or not weight:
            return source
        var num = 0
        var den = 1
        comptime for c in range(3):
            var shift = UInt32(8+8*c)
            var bg = Int((self.color >> shift) & 255)
            var delta = Int((source >> shift) & 255)-bg
            var distance = abs(delta)
            if distance > self.transparent:
                var end = min(self.opaque,255-bg if delta > 0 else bg)
                if distance >= end:
                    return source
                var n = distance-self.transparent
                var d = end-self.transparent
                if n*den > num*d:
                    num = n
                    den = d
        # Interpolate premultiplied results with selection coverage before
        # converting back to straight RGB. Keep hidden RGB at zero alpha.
        var original = den*(255-weight)
        var total = original+weight*num
        var scale = 255*den
        var result = UInt32((alpha*total+scale//2)//scale)
        if not result or not num:
            return (source & 0xFFFFFF00) | result
        comptime for c in range(3):
            var shift = UInt32(8+8*c)
            var bg = Int((self.color >> shift) & 255)
            var value = Int((source >> shift) & 255)
            var foreground = min(255*num,max(0,bg*num+(value-bg)*den))
            var mixed = (original*value+weight*foreground+total//2)//total
            result |= UInt32(mixed) << shift
        return result
