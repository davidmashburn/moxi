"""Analytic pixel selection. No mask allocation for empty space or interiors."""
from std.math import abs


@fieldwise_init
struct PixelMarquee(ImplicitlyCopyable, Equatable):
    """Continuous pixel-edge coordinates, normally in page space.

    An inactive marquee passes the entire plane. A positive-area marquee
    restricts brush and bucket coverage even when it misses the layer.
    """
    var left: Float64
    var top: Float64
    var right: Float64
    var bottom: Float64
    var ellipse: Bool
    var inverted: Bool

    @staticmethod
    def all() -> Self:
        return Self(0,0,0,0,False,False)

    def active(self) -> Bool:
        return self.left < self.right and self.top < self.bottom

    def local(self, x: Int, y: Int) -> Self:
        return Self(self.left-Float64(x),self.top-Float64(y),
                    self.right-Float64(x),self.bottom-Float64(y),self.ellipse,self.inverted)

    def uniform(self, left: Int, top: Int, right: Int, bottom: Int) -> Int:
        """Classify a nonempty, half-open tile. Return -1 for uncertain edges."""
        if not self.active():
            return 255
        if (Float64(right) <= self.left or Float64(bottom) <= self.top
                or Float64(left) >= self.right or Float64(top) >= self.bottom):
            return 255 if self.inverted else 0
        # Both shapes are convex. If all four corner pixels pass in full,
        # every intervening cell also passes, including ellipse subsamples.
        if (self._inside(Float64(left),Float64(top)) == 255
                and self._inside(Float64(right-1),Float64(top)) == 255
                and self._inside(Float64(left),Float64(bottom-1)) == 255
                and self._inside(Float64(right-1),Float64(bottom-1)) == 255):
            return 0 if self.inverted else 255
        return -1

    def coverage(self, x: Int, y: Int) -> UInt8:
        if not self.active():
            return 255
        var value = self._inside(Float64(x),Float64(y))
        return 255-value if self.inverted else value

    def _inside(self, x: Float64, y: Float64) -> UInt8:
        if x >= self.right or x+1 <= self.left or y >= self.bottom or y+1 <= self.top:
            return 0
        if not self.ellipse:
            var w = min(x+1,self.right)-max(x,self.left)
            var h = min(y+1,self.bottom)-max(y,self.top)
            return UInt8(Int(w*h*255+0.5))
        # Reject exterior and accept interior cells by their nearest and
        # farthest corners. Supersample only the one-pixel boundary band.
        var width = self.right-self.left
        var height = self.bottom-self.top
        var dx = abs((x-self.left)*2+1-width)
        var dy = abs((y-self.top)*2+1-height)
        var far_x = (dx+1)/width
        var far_y = (dy+1)/height
        if far_x*far_x+far_y*far_y <= 1:
            return 255
        var near_x = max(0.0,dx-1)/width
        var near_y = max(0.0,dy-1)/height
        if near_x*near_x+near_y*near_y >= 1:
            return 0
        var hits = 0
        for j in range(8):
            var sy = (dy+(Float64(j)-3.5)*0.25)/height
            for i in range(8):
                var sx = (dx+(Float64(i)-3.5)*0.25)/width
                hits += Int(sx*sx+sy*sy <= 1)
        return UInt8((255*hits+32)//64)
