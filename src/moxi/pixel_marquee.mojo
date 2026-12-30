"""Analytic pixel selection. No mask allocation for empty space or interiors."""
from std.math import abs, acos, sqrt


def _ellipse_area(x: Float64, y: Float64) -> Float64:
    """Signed unit disk area from the origin to (x,y), clipped at each axis."""
    var u = min(abs(x),1.0)
    var v = min(abs(y),1.0)
    var area = u*v
    if u*u+v*v > 1:
        # Integrate the circular arc between the top and right edges.
        area = (u*sqrt(1-u*u)+v*sqrt(1-v*v)+1.5707963267948966-acos(u)-acos(v))*0.5
    return -area if (x < 0) != (y < 0) else area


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
    var feather: Int

    def __init__(out self, left: Float64, top: Float64, right: Float64, bottom: Float64,
                 ellipse: Bool, inverted: Bool, feather: Int = 0):
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
        self.ellipse = ellipse
        self.inverted = inverted
        self.feather = max(0,feather)

    @staticmethod
    def all() -> Self:
        return Self(0,0,0,0,False,False)

    def active(self) -> Bool:
        return self.left < self.right and self.top < self.bottom

    def local(self, x: Int, y: Int) -> Self:
        return Self(self.left-Float64(x),self.top-Float64(y),
                    self.right-Float64(x),self.bottom-Float64(y),self.ellipse,self.inverted,self.feather)

    def uniform(self, left: Int, top: Int, right: Int, bottom: Int) -> Int:
        """Classify a nonempty, half-open tile. Return -1 for uncertain edges."""
        if not self.active():
            return 255
        var r = Float64(self.feather)
        if (Float64(right)+r <= self.left or Float64(bottom)+r <= self.top
                or Float64(left)-r >= self.right or Float64(top)-r >= self.bottom):
            return 255 if self.inverted else 0
        if self.feather:
            # Accept only if the shape contains every filter window.
            var horizontal = min(Float64(left)-self.left,self.right-Float64(right))-r
            var vertical = min(Float64(top)-self.top,self.bottom-Float64(bottom))-r
            if horizontal < 0 or vertical < 0:
                return -1
            if self.ellipse:
                var dx = 1-2*horizontal/(self.right-self.left)
                var dy = 1-2*vertical/(self.bottom-self.top)
                if dx*dx+dy*dy > 1:
                    return -1
            return 0 if self.inverted else 255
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
        if self.feather:
            return self._soft(x,y)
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

    def _soft(self, x: Float64, y: Float64) -> UInt8:
        # Average continuous coverage in a (2r+1)-pixel square. Cost depends
        # on the shape, never on radius or the area of the selection.
        var r = Float64(self.feather)
        var span = 2*r+1
        var w = min(x+1+r,self.right)-max(x-r,self.left)
        var h = min(y+1+r,self.bottom)-max(y-r,self.top)
        if w <= 0 or h <= 0:
            return 0
        if not self.ellipse:
            return UInt8(Int(w*h*255/(span*span)+0.5))
        var a = (self.right-self.left)*0.5
        var b = (self.bottom-self.top)*0.5
        var dx = abs(x+0.5-self.left-a)
        var dy = abs(y+0.5-self.top-b)
        var x0 = (dx-r-0.5)/a
        var x1 = (dx+r+0.5)/a
        var y0 = (dy-r-0.5)/b
        var y1 = (dy+r+0.5)/b
        if x1*x1+y1*y1 <= 1:
            return 255
        var near_x = max(0.0,x0)
        var near_y = max(0.0,y0)
        if near_x*near_x+near_y*near_y >= 1:
            return 0
        var area = (_ellipse_area(x1,y1)-_ellipse_area(x0,y1)
                    -_ellipse_area(x1,y0)+_ellipse_area(x0,y0))*a*b
        return UInt8(Int(max(0.0,min(255.0,area*255/(span*span)))+0.5))
