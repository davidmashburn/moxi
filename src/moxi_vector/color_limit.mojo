"""Match or reduce the pending palette using distances in Oklab."""
from std.math import pow
from .palette import Palette, MAX_SWATCHES, RGB_BITS


def _linear(byte: UInt32) -> Float64:
    var v = Float64(byte & 255)/255
    return v/12.92 if v <= 0.04045 else pow((v+0.055)/1.055,Float64(2.4))


struct Lab(ImplicitlyCopyable):
    var light: Float64
    var a: Float64
    var b: Float64

    def __init__(out self, rgb: UInt32):
        # Linear sRGB to Oklab. The sRGB cube has nonnegative cone responses.
        var r = _linear(rgb >> 24)
        var g = _linear(rgb >> 16)
        var b = _linear(rgb >> 8)
        var third = Float64(1)/3
        var l = pow(0.4122214708*r+0.5363325363*g+0.0514459929*b,third)
        var m = pow(0.2119034982*r+0.6806995451*g+0.1073969566*b,third)
        var s = pow(0.0883024619*r+0.2817188376*g+0.6299787005*b,third)
        self.light = 0.2104542553*l+0.793617785*m-0.0040720468*s
        self.a = 1.9779984951*l-2.428592205*m+0.4505937099*s
        self.b = 0.0259040371*l+0.7827717662*m-0.808675766*s

    def distance2(self, other: Self) -> Float64:
        var dl = self.light-other.light
        var da = self.a-other.a
        var db = self.b-other.b
        return dl*dl+da*da+db*db


def match_colors(mut mapping: Palette, colors: List[UInt32]) -> Bool:
    """Map unpinned replacements to the nearest supplied RGB, in library order."""
    if not mapping.ready() or not 0 < len(colors) <= MAX_SWATCHES:
        return False
    var labs = List[Lab](capacity=len(colors))
    for color in colors:
        labs.append(Lab(color))
    var changed = False
    for i in range(len(mapping.rows)):
        var row = mapping.rows[i]
        if row.pinned:
            continue
        var source = Lab(row.target)
        var best = 0
        var cost = source.distance2(labs[0])
        for j in range(1,len(colors)):
            var d = source.distance2(labs[j])
            if d < cost:
                cost = d
                best = j
        var rgb = colors[best] & RGB_BITS
        if rgb != row.target:
            mapping.rows[i].target = rgb
            changed = True
    return changed


def can_limit(mapping: Palette) -> Bool:
    if len(mapping.rows) < 2:
        return False
    var distinct = False
    var free = False
    for row in mapping.rows:
        distinct = distinct or row.target != mapping.rows[0].target
        if not row.pinned and not free:
            var fixed = False
            for other in mapping.rows:
                if other.pinned and other.target == row.target:
                    fixed = True
                    break
            free = not fixed
        if distinct and free:
            return True
    return False


struct ColorLimit(Movable):
    var colors: List[UInt32]
    var choices: List[UInt8]
    var minimum: Int
    var count: Int

    def __init__(out self, mapping: Palette):
        # A column per input row and a row per distinct output count.
        # Duplicate targets have zero distance and are selected only once.
        var n = len(mapping.rows)
        self.colors = List[UInt32](capacity=n)
        self.choices = List[UInt8](capacity=n*n)
        self.minimum = 1
        var labs = List[Lab](capacity=n)
        for row in mapping.rows:
            labs.append(Lab(row.target))
        var distance = List[Float64](capacity=n*n)
        for a in labs:
            for b in labs:
                distance.append(a.distance2(b))
        var best = List[Float64](length=n,fill=Float64(1e30))
        var nearest = List[UInt8](length=n,fill=0)
        for rank in range(n):
            var pick = -1
            var score = Float64(1e30)
            for i in range(n):
                if best[i] == 0:
                    continue
                if mapping.rows[i].pinned:
                    pick = i
                    self.minimum = rank+1
                    break
                # Minimize remaining error after adding one real swatch.
                var error = Float64(0)
                for j in range(n):
                    error += Float64(mapping.rows[j].count)*min(best[j],distance[i*n+j])
                if error < score:
                    pick = i
                    score = error
            if pick < 0:
                break
            self.colors.append(mapping.rows[pick].target)
            for j in range(n):
                var d = distance[pick*n+j]
                if d < best[j]:
                    best[j] = d
                    nearest[j] = UInt8(rank)
                self.choices.append(nearest[j])
        self.count = len(self.colors)

    def update(mut self, mut mapping: Palette, count: Int):
        var n = len(mapping.rows)
        assert len(self.choices) == n*len(self.colors) and n > 0
        self.count = min(len(self.colors),max(self.minimum,count))
        var start = (self.count-1)*n
        for i in range(n):
            mapping.rows[i].target = self.colors[Int(self.choices[start+i])]
