"""Fixed elliptical Blob nib. Work in unit-aspect space for the whole sweep."""
from std.math import cos, sin
from .bezier import BezierPath
from .ink import InkVertex, InkQuad, ink_quad
from .outline import OUTLINE_POINTS, stroke_outline


struct Nib(ImplicitlyCopyable):
    var c: Float64
    var s: Float64
    var ratio: Float64

    def __init__(out self, degrees: Int, roundness: Int):
        var t = Float64(max(-90,min(90,degrees)))*0.017453292519943295
        self.c = cos(t)
        self.s = sin(t)
        self.ratio = Float64(max(5,min(100,roundness)))/100

    def normalize(self, p: InkVertex) -> InkVertex:
        return InkVertex(self.c*p.x+self.s*p.y,(self.c*p.y-self.s*p.x)/self.ratio,p.width)

    def point(self, x: Float64, y: Float64) -> InkVertex:
        return InkVertex(self.c*x-self.s*y*self.ratio,self.s*x+self.c*y*self.ratio,0)

    def strip(self, a: InkVertex, b: InkVertex) -> InkQuad:
        var q = ink_quad(self.normalize(a), self.normalize(b))
        return InkQuad(self.point(q.a.x,q.a.y),self.point(q.b.x,q.b.y),
                       self.point(q.c.x,q.c.y),self.point(q.d.x,q.d.y))

    def outline(self, points: List[InkVertex], limit: Int) raises -> BezierPath:
        if self.ratio == 1:
            return stroke_outline(points,limit)
        if not 1 <= len(points) <= OUTLINE_POINTS:
            raise Error("Select a shorter stroke")
        # Translate before expansion so a small mark far down the page does
        # not exhaust the contact solver's coordinate budget.
        var origin = points[0]
        var source = List[InkVertex](capacity=len(points))
        for p in points:
            source.append(self.normalize(InkVertex(p.x-origin.x,p.y-origin.y,p.width)))
        var path = stroke_outline(source,limit)
        for i in range(path.count()):
            var k = path.knot(i)
            var p = self.point(k.x,k.y)
            var a = self.point(k.in_x,k.in_y)
            var b = self.point(k.out_x,k.out_y)
            k.x = p.x+origin.x
            k.y = p.y+origin.y
            k.in_x = a.x+origin.x
            k.in_y = a.y+origin.y
            k.out_x = b.x+origin.x
            k.out_y = b.y+origin.y
            path.set_knot(i,k)
        return path^
