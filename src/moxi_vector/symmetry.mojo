"""Expand a single brush gesture into independently editable images."""
from std.math import cos, sin
from .gradient import Gradient
from .bezier import BezierKnot, BezierPath
from .fill import fill_valid
from .ink import InkVertex
from .studio import Mark, Studio, MAX_PATH_KNOTS

comptime MAX_TILT = 90
comptime MAX_SOURCE = 16384
comptime MAX_SAMPLES = 65536


comptime MIN_SPOKES = 2
comptime MAX_SPOKES = 8


@fieldwise_init
struct BrushImage(ImplicitlyCopyable):
    """One orthogonal map. Keep a fast identity path for ordinary painting."""
    var index: Int
    var cx: Float64
    var cy: Float64
    var a: Float64
    var b: Float64
    var c: Float64
    var d: Float64

    @staticmethod
    def original() -> Self:
        return Self(0,0,0,1,0,0,1)

    def x(self, x: Float64, y: Float64) -> Float64:
        if not self.index:
            return x
        if self.b == 0:
            return x if self.a == 1 else 2*self.cx-x
        return self.cx+self.a*(x-self.cx)+self.c*(y-self.cy)

    def y(self, x: Float64, y: Float64) -> Float64:
        if not self.index:
            return y
        if self.b == 0:
            return y if self.d == 1 else 2*self.cy-y
        return self.cy+self.b*(x-self.cx)+self.d*(y-self.cy)

    def vector_x(self, x: Float64, y: Float64) -> Float64:
        return self.a*x+self.c*y

    def vector_y(self, x: Float64, y: Float64) -> Float64:
        return self.b*x+self.d*y

    def reversed(self) -> Bool:
        return self.a*self.d < self.b*self.c


@fieldwise_init
struct Mirror(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime OFF = Self(0)
    comptime X = Self(1)
    comptime Y = Self(2)
    comptime BOTH = Self(3)

    comptime PAIRED = 16

    @staticmethod
    def radial(spokes: Int, paired: Bool = False) -> Self:
        return Self(Self.BOTH.value+spokes-MIN_SPOKES+1+(Self.PAIRED if paired else 0))

    def paired(self) -> Bool:
        return (self.value & Self.PAIRED) != 0

    def sectors(self) -> Int:
        return (self.value & ~Self.PAIRED)-Self.BOTH.value-1+MIN_SPOKES

    def rotating(self) -> Bool:
        return self.value > Self.BOTH.value

    def count(self) -> Int:
        if self.rotating():
            return self.sectors()*(2 if self.paired() else 1)
        return 1 if not self.value else (4 if self == Self.BOTH else 2)

    def source_limit(self) -> Int:
        return min(MAX_SOURCE,MAX_SAMPLES//self.count())

    def image(self, index: Int, cx: Float64, cy: Float64, tilt: Int = 0) -> BrushImage:
        if not index:
            return BrushImage.original()
        if not self.rotating():
            var flip = index if self == Self.BOTH else self.value
            if flip == Self.BOTH.value:
                return BrushImage(index,cx,cy,-1,0,0,-1)
            # Rotate the reflection about its pivot. The two axis images are
            # negatives of one another, and composing them gives a half turn.
            var sign = Float64(-1 if flip == Self.X.value else 1)
            var diagonal = sign
            var cross = Float64(0)
            if abs(tilt) == MAX_TILT:
                diagonal = -sign
            elif abs(tilt) == 45:
                diagonal = 0
                cross = sign if tilt > 0 else -sign
            elif tilt:
                var turn = Float64(tilt)*3.141592653589793/90
                diagonal = sign*cos(turn)
                cross = sign*sin(turn)
            return BrushImage(index,cx,cy,diagonal,cross,cross,-diagonal)
        var n = self.sectors()
        if index < n:
            return Self.rotation(index,n,cx,cy)
        # Apply the vertical reflection first, then rotate. Negating
        # the first column also turns the zero-sector identity into Flip X.
        var m = Self.rotation(index-n,n,cx,cy)
        return BrushImage(index,cx,cy,-m.a,-m.b,m.c,m.d)

    @staticmethod
    def rotation(index: Int, n: Int, cx: Float64, cy: Float64) -> BrushImage:
        if not index:
            return BrushImage.original()
        if 2*index == n:
            return BrushImage(index,cx,cy,-1,0,0,-1)
        if 4*index == n or 4*index == 3*n:
            var side = Float64(1 if 4*index == n else -1)
            return BrushImage(index,cx,cy,0,side,-side,0)
        var angle = 6.283185307179586*Float64(index)/Float64(n)
        var c = cos(angle)
        var s = sin(angle)
        return BrushImage(index,cx,cy,c,s,-s,c)


def reflect_gesture(mut stage: Studio, mode: Mirror, width: Float64, height: Float64) raises:
    if (not 1 <= mode.value <= Mirror.BOTH.value or not (Float64(1) <= width <= 1e5 and Float64(1) <= height <= 1e5)):
        raise Error("Invalid symmetry source")
    expand_gesture(stage,mode,width/2,height/2)


def expand_gesture(mut stage: Studio, mode: Mirror, cx: Float64, cy: Float64, tilt: Int = 0) raises:
    """Private batch only. Discard the entire batch if any image fails."""
    if (mode.value < 1 or (mode.rotating() and not MIN_SPOKES <= mode.sectors() <= MAX_SPOKES)
            or not -MAX_TILT <= tilt <= MAX_TILT or (mode.rotating() and tilt != 0)
            or not (Float64(0) <= cx <= 1e5 and Float64(0) <= cy <= 1e5)
            or len(stage.marks) != 1 or not stage.can_touch(0) or stage.marks[0].placement >= 0):
        raise Error("Invalid symmetry source")
    var filled = stage.marks[0].filled
    var color = stage.marks[0].color
    var pen = stage.marks[0].curve >= 0
    if not pen and (not 0 < len(stage.marks[0].points) <= mode.source_limit()
                    or (filled and not fill_valid(stage.marks[0].points))):
        raise Error("Invalid mirrored stroke")
    for i in range(1,mode.count()):
        var m = mode.image(i,cx,cy,tilt)
        if pen:
            var next = BezierPath(MAX_PATH_KNOTS)
            ref source = stage.curves[0]
            for k in source._knots:
                next.append_knot(BezierKnot(m.x(k.x,k.y),m.y(k.x,k.y),
                    m.x(k.in_x,k.in_y),m.y(k.in_x,k.in_y),m.x(k.out_x,k.out_y),m.y(k.out_x,k.out_y),k.outgoing,k.loop))
            next.set_closed(source.closed)
            next.even_odd = source.even_odd
            var weight = stage.curve_info[0].width
            var outline = stage.curve_info[0].outline
            var ramp = stage.gradients.get(0)
            if ramp.end:
                ramp = Gradient(ramp.end,m.x(ramp.x,ramp.y),m.y(ramp.x,ramp.y),
                                     m.x(ramp.u,ramp.v),m.y(ramp.u,ramp.v),ramp.radial,
                                     m.vector_x(ramp.sx,ramp.sy),m.vector_y(ramp.sx,ramp.sy),ramp.stops)
            stage.append_curve(next^,color,weight,0,False,filled,outline,ramp)
            if stage.curve_samples_used > MAX_SAMPLES:
                raise Error("Mirrored path exceeds sample budget")
        else:
            ref points = stage.marks[0].points
            var copy = List[InkVertex](capacity=len(points))
            for p in points:
                var v = InkVertex(m.x(p.x,p.y),m.y(p.x,p.y),p.width)
                if not (abs(v.x) <= 1e12 and abs(v.y) <= 1e12 and Float64(0) <= v.width <= 1e6):
                    raise Error("Invalid reflected sample")
                copy.append(v)
            if filled and not fill_valid(copy):
                raise Error("Collapsed reflection")
            stage.append_mark(Mark(copy^,color,0,filled))
