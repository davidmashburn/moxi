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

    def place(self, line: Lettering, size: Float64, alignment: Baseline,
              reverse: Bool = False, lift: Float64 = 0) raises -> BezierPath:
        """Lift is in ems, positive toward the tops of the letters."""
        if not self.fits(line,size) or not (0 <= alignment.value <= 2 and lift >= -1 and lift <= 1):
            raise Error("Caption does not fit")
        var scale = size/EM
        var start = (self.length-Float64(line.advance)*scale)*Float64(alignment.value)/2
        var result = BezierPath(MAX_PATH_KNOTS)
        for letter in line.letters:
            if letter.first == letter.end:
                continue
            var origin = Float64(letter.origin)+Float64(letter.advance)/2
            var d = start+origin*scale
            if reverse:
                d = self.length-d
            var p = self.measure.at(d)
            # Smooth the direction across flattening seams while keeping
            # the glyph centered on the guide and its contours undeformed.
            var radius = min(size*0.025,Float64(letter.advance)*scale/4)
            var tangent = self.measure.direction(d,radius)
            var factor = -scale if reverse else scale
            var c = tangent.x*factor
            var s = tangent.y*factor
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
