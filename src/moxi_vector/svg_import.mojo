"""Bounded path decoder for the ordinary SVG reader."""
from std.math import isfinite, sqrt, sin, cos, atan2, ceil
from .arcs import EllipticArc, PI
from .bezier import BezierPath, BezierKnot, BEZIER_MAX_KNOTS, bezier_fill_valid
from .shapes import ShapeKind, shape_path

comptime SVG_IMPORT_MAX_PATH_BYTES = 4*1024*1024
comptime SVG_IMPORT_ARC_MAX_ERROR = 0.001


@fieldwise_init
struct SvgImportTransform(ImplicitlyCopyable):
    var a: Float64
    var b: Float64
    var c: Float64
    var d: Float64
    var e: Float64
    var f: Float64

    @staticmethod
    def identity() -> Self:
        return Self(1,0,0,1,0,0)

    def valid(self) -> Bool:
        return (isfinite(self.a) and isfinite(self.b) and isfinite(self.c)
                and isfinite(self.d) and isfinite(self.e) and isfinite(self.f)
                and max(abs(self.a),max(abs(self.b),max(abs(self.c),abs(self.d)))) <= 1e6
                and max(abs(self.e),abs(self.f)) <= 1e12)

    def stroke_scale(self) raises -> Float64:
        """Reject anisotropic/sheared/degenerate stroke pens instead of losing shape."""
        if not self.valid():
            raise Error('Invalid SVG transform')
        var u = self.a*self.a+self.b*self.b
        var v = self.c*self.c+self.d*self.d
        if u <= 0 or abs(u-v) > 1e-12*max(u,v) or abs(self.a*self.c+self.b*self.d) > 1e-12*max(u,v):
            raise Error('Unsupported anisotropic SVG stroke transform')
        return sqrt(u)


struct _PathNumbers:
    var source: String
    var position: Int

    def __init__(out self, source: String):
        self.source = source
        self.position = 0

    def space(mut self):
        var bytes = self.source.as_bytes()
        while self.position < len(bytes) and (bytes[self.position] == 32 or bytes[self.position] == 9
                or bytes[self.position] == 10 or bytes[self.position] == 13):
            self.position += 1

    def number(mut self, comma: Bool) raises -> Float64:
        self.space()
        var bytes = self.source.as_bytes()
        if comma and self.position < len(bytes) and bytes[self.position] == 44:
            self.position += 1
            while self.position < len(bytes) and (bytes[self.position] == 32 or bytes[self.position] == 9
                    or bytes[self.position] == 10 or bytes[self.position] == 13):
                self.position += 1
        var start = self.position
        if self.position < len(bytes) and (bytes[self.position] == 43 or bytes[self.position] == 45):
            self.position += 1
        var digits = 0
        while self.position < len(bytes) and 48 <= Int(bytes[self.position]) <= 57:
            self.position += 1
            digits += 1
        if self.position < len(bytes) and bytes[self.position] == 46:
            self.position += 1
            while self.position < len(bytes) and 48 <= Int(bytes[self.position]) <= 57:
                self.position += 1
                digits += 1
        if digits == 0:
            raise Error('SVG path expected number')
        if self.position < len(bytes) and (bytes[self.position] == 69 or bytes[self.position] == 101):
            self.position += 1
            if self.position < len(bytes) and (bytes[self.position] == 43 or bytes[self.position] == 45):
                self.position += 1
            var exponent_start = self.position
            while self.position < len(bytes) and 48 <= Int(bytes[self.position]) <= 57:
                self.position += 1
            if self.position == exponent_start:
                raise Error('SVG path exponent missing')
        if self.position-start > 96:
            raise Error('SVG path number length cap')
        var value = Float64(String(unsafe_from_utf8=bytes[start:self.position]))
        if not isfinite(value) or abs(value) > 1e12:
            raise Error('SVG path coordinate bound')
        return value


    def flag(mut self) raises -> Bool:
        self.space()
        var bytes = self.source.as_bytes()
        if self.position < len(bytes) and bytes[self.position] == 44:
            self.position += 1
            while self.position < len(bytes) and (bytes[self.position] == 32 or bytes[self.position] == 9
                    or bytes[self.position] == 10 or bytes[self.position] == 13):
                self.position += 1
        if self.position == len(bytes) or (bytes[self.position] != 48 and bytes[self.position] != 49):
            raise Error('SVG arc flag must be 0 or 1')
        var value = bytes[self.position] == 49
        self.position += 1
        return value


def _resolution(radius: Float64, error: Float64, transform: SvgImportTransform) raises -> Int:
    # Largest singular value: exact operator bound without sqrt(2) excess for
    # similarity transforms. This lets tiny native circles retain four cubics.
    var u = transform.a*transform.a+transform.b*transform.b
    var v = transform.c*transform.c+transform.d*transform.d
    var dot = transform.a*transform.c+transform.b*transform.d
    var scale = sqrt((u+v+sqrt((u-v)*(u-v)+4*dot*dot))/2)
    var numeric = scale*error
    numeric += 64e-15*max(Float64(1),max(abs(transform.e),abs(transform.f)))
    var segments = 4
    var conic_error = 2.726e-4
    if scale*radius*conic_error+numeric > SVG_IMPORT_ARC_MAX_ERROR:
        segments = 8
        conic_error = 4.246e-6
    if scale*radius*conic_error+numeric > SVG_IMPORT_ARC_MAX_ERROR:
        segments = 16
        conic_error = 6.633e-8
    if scale*radius*conic_error+numeric > SVG_IMPORT_ARC_MAX_ERROR:
        segments = 32
        conic_error = 1.037e-9
    if scale*radius*conic_error+numeric > SVG_IMPORT_ARC_MAX_ERROR:
        segments = 64
        conic_error = 1.620e-11
    if scale*radius*conic_error+numeric > SVG_IMPORT_ARC_MAX_ERROR:
        raise Error('SVG conic error or numeric precision cap')
    return segments


def _ellipse_arc(mut path: BezierPath, x: Float64, y: Float64, nx: Float64, ny: Float64,
                 rx: Float64, ry: Float64, rotation: Float64, large: Bool, sweep: Bool,
                 t: SvgImportTransform) raises:
    """SVG 2 B.2 endpoint conversion in unit-circle coordinates."""
    if x == nx and y == ny:
        return
    if rx == 0 or ry == 0:
        path.append_line(t.a*nx+t.c*ny+t.e,t.b*nx+t.d*ny+t.f)
        return
    var dx = (x-nx)/2
    var dy = (y-ny)/2
    if rotation == 0 and ((dy == 0 and abs(dx) == rx) or (dx == 0 and abs(dy) == ry)
            or (not large and max(abs(2*abs(dx)/rx-1),abs(2*abs(dy)/ry-1)) <= 1e-10)):
        # Preserve exact cardinals and the previous knot count for primitives.
        _axis_arc(path,x,y,nx,ny,rx,ry,large,sweep,t)
        return
    if min(rx,ry) < 1e-12 or abs(rotation) > 1e6:
        raise Error("SVG arc precision limit")
    var phi = rotation*PI/180
    var c = cos(phi)
    var s = sin(phi)
    var px = (c*dx+s*dy)/rx
    var py = (-s*dx+c*dy)/ry
    var length = sqrt(px*px+py*py)
    if not isfinite(length) or length < 1e-14:
        raise Error("SVG arc chord precision limit")
    # Radii too small to span the endpoints grow together. In that case
    # the only possible center is the midpoint.
    var radius_x = rx*max(Float64(1),length)
    var radius_y = ry*max(Float64(1),length)
    var half = min(Float64(1),length)
    var offset = sqrt((1-half)*(1+half))
    var side = -offset if large == sweep else offset
    var ox = side*(py/length)
    var oy = -side*(px/length)
    var start = (px/length*half-ox,py/length*half-oy)
    var angle = 2*atan2(half,offset)
    if large:
        angle = 2*PI-angle
    if not sweep:
        angle = -angle

    # Budget the roundoff in the normalized chord, its direction and the
    # square root recovered near a diameter. Above the correction threshold
    # the center offset is identically zero. Reject borderline huge inputs.
    var radius = max(radius_x,radius_y)
    var extent = max(max(abs(x),abs(y)),max(abs(nx),abs(ny)))
    var epsilon = 32e-15*(1+abs(phi))*(abs(dx)+abs(dy))/min(rx,ry)
    var uncertainty = 4*epsilon/length
    if length <= 1+epsilon:
        uncertainty += 4*min(sqrt(3*epsilon),3*epsilon/max(offset,1e-15))
    var error = radius*uncertainty+128e-15*max(Float64(1),max(radius,extent))
    var segments = _resolution(radius,error,t)
    var steps = max(1,Int(ceil(abs(angle)*Float64(segments)/(2*PI))))

    # Linear parts compose on the two axis vectors. Translation is applied
    # only to the center and the final authored endpoint.
    var ux = (t.a*c+t.c*s)*radius_x
    var uy = (t.b*c+t.d*s)*radius_x
    var vx = (t.c*c-t.a*s)*radius_y
    var vy = (t.d*c-t.b*s)*radius_y
    var mx = (x+nx)/2
    var my = (y+ny)/2
    var arc = EllipticArc(t.a*mx+t.c*my+t.e+ux*ox+vx*oy,
                          t.b*mx+t.d*my+t.f+uy*ox+vy*oy,ux,uy,vx,vy)
    arc.append(path,start,angle,steps,t.a*nx+t.c*ny+t.e,t.b*nx+t.d*ny+t.f)


def _axis_arc(mut path: BezierPath, x: Float64, y: Float64, nx: Float64, ny: Float64,
              rx: Float64, ry: Float64, large: Bool, sweep: Bool,
              transform: SvgImportTransform) raises:
    """Specialized axis-aligned quarter arcs and exact diameters.

    Quarter endpoint residuals below 1e-10 relative are bounded conservatively
    in the error allowance. Here the SVG center factor sqrt((1-lambda)/lambda)
    has lambda within 1e-10 of 1/2: its residual is at most 3r. Center and end
    angle displacements plus overridden endpoint controls fit within 64*R*r.
    Diameter equality is strict: near-diameter SVG
    center recovery is ill-conditioned and must not use that quarter guard.
    """
    var dx = nx-x
    var dy = ny-y
    var cx: Float64
    var cy: Float64
    var first: Int
    var quarters = 1
    var residual: Float64 = 0
    if dy == 0 and abs(dx) == 2*rx:
        cx = x+dx/2
        cy = y
        first = 3 if dx > 0 else 1
        quarters = 2
    elif dx == 0 and abs(dy) == 2*ry:
        cx = x
        cy = y+dy/2
        first = 0 if dy > 0 else 2
        quarters = 2
    elif dx != 0 and dy != 0 and not large:
        residual = max(abs(abs(dx)/rx-1),abs(abs(dy)/ry-1))
        if residual > 1e-10:
            raise Error('Only quarter/diameter axis SVG arcs supported')
        if ((dx > 0) == (dy > 0)) == sweep:
            cx = x
            cy = ny
            first = 0 if dy > 0 else 2
        else:
            cx = nx
            cy = y
            first = 3 if dx > 0 else 1
    else:
        raise Error('Only quarter/diameter axis SVG arcs supported')
    var radius = max(rx,ry)
    var extent = max(max(abs(x),abs(y)),max(max(abs(nx),abs(ny)),radius))
    var error = 64*radius*residual+64e-15*max(Float64(1),extent)
    var segments = _resolution(radius,error,transform)
    var steps = quarters*(segments//4)
    if path.count()+steps > path.max_knots:
        raise Error('SVG arc knot cap')
    var ellipse = shape_path(ShapeKind.ELLIPSE,cx-rx,cy-ry,cx+rx,cy+ry,
                             ellipse_segments=segments)
    var start = first*(segments//4)
    for i in range(steps):
        var index = (start+i)%segments if sweep else (start-i-1+segments)%segments
        var s = ellipse.segment(index)
        var c1 = s.p1 if sweep else s.p2
        var c2 = s.p2 if sweep else s.p1
        var end = s.p3 if sweep else s.p0
        if i == steps-1:
            end.x = nx
            end.y = ny
        path.append_cubic(transform.a*c1.x+transform.c*c1.y+transform.e,
                          transform.b*c1.x+transform.d*c1.y+transform.f,
                          transform.a*c2.x+transform.c*c2.y+transform.e,
                          transform.b*c2.x+transform.d*c2.y+transform.f,
                          transform.a*end.x+transform.c*end.y+transform.e,
                          transform.b*end.x+transform.d*end.y+transform.f)


def import_svg_path(data: String, transform: SvgImportTransform = SvgImportTransform.identity(),
                    filled: Bool = False, max_knots: Int = BEZIER_MAX_KNOTS,
                    max_bytes: Int = SVG_IMPORT_MAX_PATH_BYTES) raises -> BezierPath:
    """Decode one open path or one or more explicitly closed subpaths.

    Absolute/relative commands, implicit repeated operands, comma/whitespace and
    SVG scientific numbers are supported. Quadratics use equivalent cubics.
    A resolves elliptical arcs with <=0.001 world error
    including a conservative numerical allowance and 4..64 circle pieces.
    All author coordinates are transformed once; source remains untouched.
    """
    if (not transform.valid() or not 2 <= max_knots <= BEZIER_MAX_KNOTS
            or not 1 <= max_bytes <= SVG_IMPORT_MAX_PATH_BYTES or data.byte_length() > max_bytes):
        raise Error('SVG path limits')
    var parser = _PathNumbers(data)
    var path = BezierPath(max_knots)
    var command = 0
    var previous = 0
    var x: Float64 = 0
    var y: Float64 = 0
    var cx: Float64 = 0
    var cy: Float64 = 0
    var first = True
    var start = 0
    var mx: Float64 = 0
    var my: Float64 = 0
    while True:
        parser.space()
        if parser.position == data.byte_length():
            break
        var b = Int(parser.source.as_bytes()[parser.position])
        var explicit = (65 <= b <= 90 or 97 <= b <= 122)
        if explicit:
            command = b
            parser.position += 1
        elif command == 0:
            raise Error('SVG path command missing')
        var relative = 97 <= command <= 122
        var kind = command-32 if relative else command
        if path.closed and kind == 77:
            path.close_loop(start)
            start = path.count()
            path.set_closed(False)
        elif path.closed or (first and kind != 77) or (not first and kind == 77):
            raise Error('Expected M after a closed SVG subpath')
        if kind == 90:
            if not explicit or first:
                raise Error('Invalid SVG close command')
            # Conic conversion owns its terminal duplicate. Merge its incoming
            # handle so native circles remain one ordinary editable closed loop.
            # Existing nonarc author paths retain their exact original knots.
            if previous == 65 and path.count() > start+1:
                var initial = path.knot(start)
                var last = path.knot(path.count()-1)
                if initial.x == last.x and initial.y == last.y:
                    initial.in_x = last.in_x
                    initial.in_y = last.in_y
                    path.set_knot(start,initial)
                    _ = path.delete_knot(path.count()-1,preserve_shape=False)
            path.set_closed(True)
            x = mx
            y = my
            command = 0
            previous = kind
            continue
        if kind != 77 and kind != 76 and kind != 72 and kind != 86 and kind != 67 and kind != 83 and kind != 81 and kind != 84 and kind != 65:
            raise Error('Unsupported SVG path command')
        var a = parser.number(not explicit)
        var bval: Float64 = 0
        if kind != 72 and kind != 86:
            bval = parser.number(True)
        var nx = x
        var ny = y
        var c1x: Float64 = 0
        var c1y: Float64 = 0
        var c2x: Float64 = 0
        var c2y: Float64 = 0
        if kind == 65:
            var rotation = parser.number(True)
            var large = parser.flag()
            var sweep = parser.flag()
            nx = parser.number(True)+(x if relative else 0.0)
            ny = parser.number(True)+(y if relative else 0.0)
            # A no-op breaks S/T reflection without changing ownership of
            # an existing conic endpoint. A zero-radius line owns no conic.
            if nx != x or ny != y:
                previous = kind if a != 0 and bval != 0 else 76
            elif previous != 65:
                previous = 0
            _ellipse_arc(path,x,y,nx,ny,abs(a),abs(bval),rotation,large,sweep,transform)
            x = nx
            y = ny
            first = False
            continue
        if kind == 72:
            nx = a+(x if relative else 0.0)
        elif kind == 86:
            ny = a+(y if relative else 0.0)
        elif kind == 77 or kind == 76:
            nx = a+(x if relative else 0.0)
            ny = bval+(y if relative else 0.0)
        elif kind == 67:
            c1x = a+(x if relative else 0.0)
            c1y = bval+(y if relative else 0.0)
            c2x = parser.number(True)+(x if relative else 0.0)
            c2y = parser.number(True)+(y if relative else 0.0)
            nx = parser.number(True)+(x if relative else 0.0)
            ny = parser.number(True)+(y if relative else 0.0)
            cx = c2x
            cy = c2y
        elif kind == 83:
            c1x = 2*x-cx if previous == 67 or previous == 83 else x
            c1y = 2*y-cy if previous == 67 or previous == 83 else y
            c2x = a+(x if relative else 0.0)
            c2y = bval+(y if relative else 0.0)
            nx = parser.number(True)+(x if relative else 0.0)
            ny = parser.number(True)+(y if relative else 0.0)
            cx = c2x
            cy = c2y
        else:
            var qx = a+(x if relative else 0.0)
            var qy = bval+(y if relative else 0.0)
            if kind == 84:
                nx = qx
                ny = qy
                qx = 2*x-cx if previous == 81 or previous == 84 else x
                qy = 2*y-cy if previous == 81 or previous == 84 else y
            else:
                nx = parser.number(True)+(x if relative else 0.0)
                ny = parser.number(True)+(y if relative else 0.0)
            c1x = x+(qx-x)*(2.0/3.0)
            c1y = y+(qy-y)*(2.0/3.0)
            c2x = nx+(qx-nx)*(2.0/3.0)
            c2y = ny+(qy-ny)*(2.0/3.0)
            cx = qx
            cy = qy
        if kind == 77:
            mx = nx
            my = ny
            path.append_knot(BezierKnot.anchor(transform.a*nx+transform.c*ny+transform.e,
                                               transform.b*nx+transform.d*ny+transform.f))
        elif kind == 67 or kind == 83 or kind == 81 or kind == 84:
            path.append_cubic(transform.a*c1x+transform.c*c1y+transform.e,
                              transform.b*c1x+transform.d*c1y+transform.f,
                              transform.a*c2x+transform.c*c2y+transform.e,
                              transform.b*c2x+transform.d*c2y+transform.f,
                              transform.a*nx+transform.c*ny+transform.e,
                              transform.b*nx+transform.d*ny+transform.f)
        else:
            path.append_line(transform.a*nx+transform.c*ny+transform.e,
                             transform.b*nx+transform.d*ny+transform.f)
        x = nx
        y = ny
        previous = kind
        if kind == 77:
            command = 108 if relative else 76
        first = False
    if start:
        path.close_loop(start)
        path.validate_loops()
    if path.count() < 2 or (filled and not bezier_fill_valid(path)):
        raise Error('Degenerate SVG path cannot become editable mark')
    return path^
