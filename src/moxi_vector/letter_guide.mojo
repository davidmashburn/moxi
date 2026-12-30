"""Place rigid glyphs along one bounded, page-space baseline."""
from .bezier import BezierPath
from .guide import PathMeasure
from .lettering import Baseline, EM, Lettering
from .studio import MAX_PATH_KNOTS


struct LetterGuide(Movable):
    var measure: PathMeasure
    var length: Float64

    def __init__(out self, path: BezierPath, dx: Float64 = 0, dy: Float64 = 0) raises:
        self.measure = PathMeasure(path,dx,dy)
        self.length = self.measure.length

    def fits(self, line: Lettering, size: Float64) -> Bool:
        return (line.path.count() > 0 and size >= 1 and size <= 10000
                and Float64(line.advance)*size/EM <= self.length)

    def fit_size(self, line: Lettering, minimum: Int, maximum: Int) -> Int:
        """Largest supported whole size, or zero if even the minimum overflows."""
        if not 1 <= minimum <= maximum <= 10000 or not self.fits(line,Float64(minimum)):
            return 0
        var lo = minimum
        var hi = maximum
        while lo < hi:
            var mid = (lo+hi+1)//2
            if self.fits(line,Float64(mid)):
                lo = mid
            else:
                hi = mid-1
        return lo

    def position(self, line: Lettering, size: Float64, distance: Float64, reverse: Bool) -> Float64:
        """Fraction of available travel for the midpoint of the advance."""
        var d = self.length-distance if reverse else distance
        if self.measure.closed:
            return max(0.0,min(1.0,d/self.length))
        var width = Float64(line.advance)*size/EM
        if width >= self.length:
            return 0.5
        return max(0.0,min(1.0,(d-width/2)/(self.length-width)))

    def midpoint(self, line: Lettering, size: Float64, alignment: Baseline,
                 position: Optional[Float64] = None) -> Float64:
        """Distance from the reading start. A loop can slide through its seam."""
        var width = Float64(line.advance)*size/EM
        var fraction = Float64(alignment.value)/2
        if position:
            fraction = position.value()
            if self.measure.closed:
                return fraction*self.length
        return width/2 + (self.length-width)*fraction

    def place(self, line: Lettering, size: Float64, alignment: Baseline,
              reverse: Bool = False, lift: Float64 = 0,
              position: Optional[Float64] = None, upright: Bool = False) raises -> BezierPath:
        """Lift is in ems, positive toward the tops of the letters."""
        if not self.fits(line,size) or not (0 <= alignment.value <= 2 and lift >= -1 and lift <= 1):
            raise Error("Caption does not fit")
        var scale = size/EM
        if position and not Float64(0) <= position.value() <= 1:
            raise Error("Invalid lettering position")
        var width = Float64(line.advance)*scale
        var start = (self.length-width)*Float64(alignment.value)/2
        if position:
            var f = position.value()
            if self.measure.closed:
                # Both ends of the slider represent exactly the same seam.
                start = (0.0 if f == 1 else f)*self.length-width/2
            else:
                start = (self.length-width)*f
        var result = BezierPath(MAX_PATH_KNOTS)
        result._knots.reserve(line.path.count())
        for letter in line.letters:
            if letter.first == letter.end:
                continue
            var origin = Float64(letter.origin)+Float64(letter.advance)/2
            var d = start+origin*scale
            if self.measure.closed:
                if d < 0:
                    d += self.length
                elif d > self.length:
                    d -= self.length
            else:
                d = max(0.0,min(self.length,d))
            if reverse:
                d = self.length-d
            var p = self.measure.at(d)
            # Smooth the direction across flattening seams while keeping
            # the glyph centered on the guide and its contours undeformed.
            var radius = min(size*0.025,Float64(letter.advance)*scale/4)
            var c = scale
            var s: Float64 = 0
            if not upright:
                var tangent = self.measure.direction(d,radius)
                var factor = -scale if reverse else scale
                c = tangent.x*factor
                s = tangent.y*factor
            var tx = p.x-c*origin+s*lift*EM
            var ty = p.y-s*origin-c*lift*EM
            for i in range(letter.first,letter.end):
                var k = line.path._knots[i]
                var u = k.x
                k.x = tx+c*u-s*k.y
                k.y = ty+s*u+c*k.y
                u = k.in_x
                k.in_x = tx+c*u-s*k.in_y
                k.in_y = ty+s*u+c*k.in_y
                u = k.out_x
                k.out_x = tx+c*u-s*k.out_y
                k.out_y = ty+s*u+c*k.out_y
                result.append_knot(k)
        result.set_closed(True)
        return result^
