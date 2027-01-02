"""Locate a distance fraction on an author cubic without flattening it."""
from std.utils import StaticTuple
from std.math import sqrt
from .bezier import BezierSegment, axis_roots


@fieldwise_init
struct _Speed(ImplicitlyCopyable):
    var ax: Float64
    var ay: Float64
    var bx: Float64
    var by: Float64
    var cx: Float64
    var cy: Float64

    def at(self, t: Float64) -> Float64:
        var u = 1-t
        var x = u*u*self.ax+2*t*u*self.bx+t*t*self.cx
        var y = u*u*self.ay+2*t*u*self.by+t*t*self.cy
        return sqrt(x*x+y*y)

    def estimate(self, lo: Float64, hi: Float64) -> Float64:
        # Five-point Gauss-Legendre quadrature of the speed.
        var m = (lo+hi)/2
        var h = (hi-lo)/2
        var a = h*0.5384693101056831
        var b = h*0.9061798459386640
        return h*(0.5688888888888889*self.at(m)
                  +0.4786286704993665*(self.at(m-a)+self.at(m+a))
                  +0.2369268850561891*(self.at(m-b)+self.at(m+b)))

    def refine(self, lo: Float64, hi: Float64, whole: Float64, depth: Int) -> Float64:
        var m = (lo+hi)/2
        var left = self.estimate(lo,m)
        var right = self.estimate(m,hi)
        if depth == 14 or abs(left+right-whole) <= 1e-11:
            return left+right
        return (self.refine(lo,m,left,depth+1)
                +self.refine(m,hi,right,depth+1))

    def length(self, lo: Float64, hi: Float64) -> Float64:
        return self.refine(lo,hi,self.estimate(lo,hi),0)


def cubic_parameter(s: BezierSegment, fraction: Float64) -> Float64:
    """Return t for an interior fraction of travel, or zero for a point."""
    # Normalize control differences before squaring. The common scale
    # and the factor of three in the derivative cancel in the ratio.
    var a = s.p1.x-s.p0.x
    var b = s.p1.y-s.p0.y
    var c = s.p2.x-s.p1.x
    var d = s.p2.y-s.p1.y
    var e = s.p3.x-s.p2.x
    var f = s.p3.y-s.p2.y
    var scale = max(max(abs(a),abs(b)),max(max(abs(c),abs(d)),max(abs(e),abs(f))))
    if scale == 0:
        return 0
    var speed = _Speed(a/scale,b/scale,c/scale,d/scale,e/scale,f/scale)
    # Split at up to four coordinate extrema. A reversal just inside
    # an endpoint can otherwise fall between every quadrature sample.
    var cuts = StaticTuple[Float64,6](0)
    var lengths = StaticTuple[Float64,6](0)
    var n = 1
    cuts[1] = 1
    for axis in range(2):
        var x = speed.ax if axis == 0 else speed.ay
        var y = speed.bx if axis == 0 else speed.by
        var z = speed.cx if axis == 0 else speed.cy
        var roots,count = axis_roots(0,x,x+y,x+y+z)
        for j in range(count):
            var t = roots[j]
            if 0.0 < t < 1.0:
                var i = n
                while cuts[i] > t:
                    cuts[i+1] = cuts[i]
                    i -= 1
                cuts[i+1] = t
                n += 1
    var total: Float64 = 0
    for i in range(n):
        lengths[i] = speed.length(cuts[i],cuts[i+1])
        total += lengths[i]
    var goal = fraction*total
    var at = 0
    while at+1 < n and goal > lengths[at]:
        goal -= lengths[at]
        at += 1
    var lo = cuts[at]
    var hi = cuts[at+1]
    if abs(goal) <= 1e-13*total and lo > 0:
        return lo
    if abs(lengths[at]-goal) <= 1e-13*total and hi < 1:
        return hi
    # Keep Newton steps bracketed, bisecting near stationary points.
    # Only integrate the unconsumed portion of the current interval.
    var t = (lo+hi)/2
    for _ in range(44):
        var delta = speed.length(lo,t)-goal
        if abs(delta) <= 1e-11*total:
            return t
        if delta > 0:
            hi = t
        else:
            lo = t
            goal = -delta
        var v = speed.at(t)
        var guess = t-delta/v if v > 0 else lo
        t = guess if lo < guess < hi else (lo+hi)/2
    return t
