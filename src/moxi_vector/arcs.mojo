"""Editable elliptical arcs. SVG and the shape tool share the same cubic construction."""
from std.math import sin, cos, tan, isfinite
from .bezier import BezierPath
from .shapes import shape_drag_bounds, _unit, SHAPE_MAX_ELLIPSE_SEGMENTS

comptime PI = 3.1415926535897932384626433832795


@fieldwise_init
struct ArcMode(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime FULL = Self(0)
    comptime OPEN = Self(1)
    comptime PIE = Self(2)
    comptime CHORD = Self(3)


@fieldwise_init
struct EllipticArc(ImplicitlyCopyable):
    """Center and image of the two unit vectors under the ellipse map."""
    var cx: Float64
    var cy: Float64
    var ux: Float64
    var uy: Float64
    var vx: Float64
    var vy: Float64

    def append(self, mut path: BezierPath, start: Tuple[Float64,Float64], sweep: Float64,
               steps: Int, end_x: Float64, end_y: Float64) raises:
        """Start at the current knot. Pin the last anchor to the supplied endpoint."""
        if (not path.count() or not isfinite(sweep) or sweep == 0 or abs(sweep) > 2*PI
                or steps < 1 or steps > SHAPE_MAX_ELLIPSE_SEGMENTS
                or path.count()+steps > path.max_knots or abs(sweep) > Float64(steps)*PI/2):
            raise Error("Invalid or oversized elliptical arc")
        var step = sweep/Float64(steps)
        var h = (4.0/3.0)*tan(step/4)
        var x = start[0]
        var y = start[1]
        for i in range(1,steps+1):
            var angle = Float64(i)*step
            var c = cos(angle)
            var s = sin(angle)
            var u = start[0]*c-start[1]*s
            var v = start[1]*c+start[0]*s
            var p = path.knot(path.count()-1)
            var qx = end_x if i == steps else self.cx+self.ux*u+self.vx*v
            var qy = end_y if i == steps else self.cy+self.uy*u+self.vy*v
            path.append_cubic(p.x+h*(self.vx*x-self.ux*y),p.y+h*(self.vy*x-self.uy*y),
                              qx-h*(self.vx*u-self.ux*v),qy-h*(self.vy*u-self.uy*v),qx,qy)
            x = u
            y = v


def arc_path(mode: ArcMode, x0: Float64, y0: Float64, x1: Float64, y1: Float64,
             constrained: Bool, start: Int, sweep: Int) raises -> BezierPath:
    """Angles in degrees, clockwise from twelve o'clock. Full uses shape_path."""
    if (mode != ArcMode.OPEN and mode != ArcMode.PIE and mode != ArcMode.CHORD
            or start < 0 or start >= 360 or sweep < -359 or sweep > 359 or not sweep):
        raise Error("Invalid arc mode or angle")
    var box = shape_drag_bounds(x0,y0,x1,y1,constrained)
    var path = BezierPath()
    if box.is_empty():
        return path^
    var rx = (box.x1-box.x0)/2
    var ry = (box.y1-box.y0)/2
    var cx = box.x0+rx
    var cy = box.y0+ry
    var first = _unit(start,360)
    var last = _unit(start+sweep+360,360)
    path.append_line(cx+rx*first[0],cy+ry*first[1])
    var ellipse = EllipticArc(cx,cy,rx,0,0,ry)
    ellipse.append(path,first,Float64(sweep)*PI/180,(abs(sweep)+44)//45,
                   cx+rx*last[0],cy+ry*last[1])
    if mode == ArcMode.PIE:
        path.append_line(cx,cy)
    path.set_closed(mode != ArcMode.OPEN)
    return path^
