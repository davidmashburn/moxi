"""One-drag shapes baked into ordinary editable BezierPath author geometry.

Preview and commit call the same pure helper. Cancelling discards the preview;
no Studio mutation, primitive metadata, flattening or undo history lives here.
Ellipses/circular corners are bounded cubic approximations, not rational conics.
"""
from std.math import cos, sin, tan, isfinite
from .bezier import BezierPath, BezierKnot, BezierKind
from .visibility import InkBounds

comptime SHAPE_MAX_ELLIPSE_SEGMENTS = 64
comptime SHAPE_MAX_STAR_POINTS = 64
comptime MAX_SPOKE_TWIST = 0.9
comptime _PI = 3.1415926535897932384626433832795


@fieldwise_init
struct ShapeKind(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime RECTANGLE = Self(0)
    comptime ROUNDED_RECTANGLE = Self(1)
    comptime ELLIPSE = Self(2)
    comptime STAR = Self(3)
    comptime POLYGON = Self(4)


def shape_drag_bounds(x0: Float64, y0: Float64, x1: Float64, y1: Float64,
                      constrained: Bool = False) raises -> InkBounds:
    """Normalize inverted drags; a constrained drag expands the shorter axis.

    First point remains fixed. A zero delta uses the positive direction when
    constraining. A zero-area result is empty; host may add a screen-space
    minimum drag distance before committing. Coordinates must be within +/-1e12.
    """
    if (not isfinite(x0) or not isfinite(y0) or not isfinite(x1) or not isfinite(y1)
            or max(max(abs(x0),abs(y0)),max(abs(x1),abs(y1))) > 1e12):
        raise Error('Invalid shape drag')
    var end_x = x1
    var end_y = y1
    if constrained:
        var dx = x1-x0
        var dy = y1-y0
        if abs(dx) < abs(dy):
            end_x = x0+(-abs(dy) if dx < 0 else abs(dy))
        elif abs(dy) < abs(dx):
            end_y = y0+(-abs(dx) if dy < 0 else abs(dx))
    if max(abs(end_x),abs(end_y)) > 1e12:
        raise Error('Constrained shape coordinate bound')
    if end_x == x0 or end_y == y0:
        return InkBounds.empty()
    return InkBounds(min(x0,end_x),min(y0,end_y),max(x0,end_x),max(y0,end_y))


def _unit(index: Int, count: Int) -> Tuple[Float64,Float64]:
    # Exact cardinals keep the four extrema and their axis-aligned tangents.
    var i = index%count
    var quarter = count//4
    if i == 0:
        return (0,-1)
    if i == quarter:
        return (1,0)
    if i == 2*quarter:
        return (0,1)
    if i == 3*quarter:
        return (-1,0)
    var angle = -_PI/2+2*_PI*Float64(i)/Float64(count)
    return (cos(angle),sin(angle))


def _line(mut path: BezierPath, x: Float64, y: Float64) raises:
    var p = path.knot(path.count()-1)
    if p.x != x or p.y != y:
        path.append_line(x,y)


def _corner(mut path: BezierPath, cx: Float64, cy: Float64, radius: Float64,
            side: Int, segments: Int, h: Float64) raises:
    var quarter = segments//4
    for j in range(quarter):
        var a = _unit(side*quarter+j,segments)
        var b = _unit(side*quarter+j+1,segments)
        var x = cx+radius*b[0]
        var y = cy+radius*b[1]
        if side == 3 and j == quarter-1:
            var first = path.knot(0)
            x = first.x
            y = first.y
        path.append_cubic(cx+radius*(a[0]-h*a[1]),cy+radius*(a[1]+h*a[0]),
                          cx+radius*(b[0]+h*b[1]),cy+radius*(b[1]-h*b[0]),x,y)


def shape_path(kind: ShapeKind, x0: Float64, y0: Float64, x1: Float64, y1: Float64,
               constrained: Bool = False, corner_radius: Float64 = 0,
               ellipse_segments: Int = 8, star_points: Int = 5,
               inner_ratio: Float64 = 0.5, polygon_sides: Int = 6,
               spoke_twist: Float64 = 0, roundness: Float64 = 0) raises -> BezierPath:
    """New closed editable shape, or empty for zero area. No input is mutated.

    Bounds are the drag's outer ellipse for stars and polygons; their tight node bounds may
    be smaller. Stars start at top, have alternating outer/inner radial nodes,
    with spoke_twist moving only the inner nodes toward the next (+) or
    previous (-) outer tip. Roundness scales the ellipse tangent handles
    of stars and polygons from straight (0) to full (1). Rounded rectangle
    radius clamps to half the shorter dimension. ellipse_segments (4..64,
    multiple of four) is the total circle subdivision, shared by ellipses
    and all four rounded corners.
    Invalid options reject even on an empty drag, with no partially returned path.
    """
    if (kind != ShapeKind.RECTANGLE and kind != ShapeKind.ROUNDED_RECTANGLE
            and kind != ShapeKind.ELLIPSE and kind != ShapeKind.STAR and kind != ShapeKind.POLYGON):
        raise Error('Unknown shape kind')
    if (ellipse_segments < 4 or ellipse_segments > SHAPE_MAX_ELLIPSE_SEGMENTS
            or ellipse_segments%4 != 0 or star_points < 3 or star_points > SHAPE_MAX_STAR_POINTS
            or polygon_sides < 3 or polygon_sides > SHAPE_MAX_STAR_POINTS
            or not isfinite(corner_radius) or corner_radius < 0 or corner_radius > 1e12
            or not isfinite(inner_ratio) or inner_ratio <= 0 or inner_ratio > 1
            or not isfinite(spoke_twist) or abs(spoke_twist) > MAX_SPOKE_TWIST
            or not isfinite(roundness) or roundness < 0 or roundness > 1):
        raise Error('Invalid shape options')
    var box = shape_drag_bounds(x0,y0,x1,y1,constrained)
    # Construction is capped by the options; retain normal future node-edit
    # capacity instead of baking the construction limit into author geometry.
    var path = BezierPath()
    if box.is_empty():
        return path^
    var rx = (box.x1-box.x0)/2
    var ry = (box.y1-box.y0)/2
    var cx = box.x0+rx
    var cy = box.y0+ry
    var radius = min(corner_radius,min(rx,ry))
    if kind == ShapeKind.RECTANGLE or (kind == ShapeKind.ROUNDED_RECTANGLE and radius == 0):
        path.append_line(box.x0,box.y0)
        path.append_line(box.x1,box.y0)
        path.append_line(box.x1,box.y1)
        path.append_line(box.x0,box.y1)
    elif kind == ShapeKind.ELLIPSE:
        var h = (4.0/3.0)*tan(_PI/(2*Float64(ellipse_segments)))
        for i in range(ellipse_segments):
            var u = _unit(i,ellipse_segments)
            var x = cx+rx*u[0]
            var y = cy+ry*u[1]
            if i == 0:
                y = box.y0
            elif i == ellipse_segments//4:
                x = box.x1
            elif i == ellipse_segments//2:
                y = box.y1
            elif i == 3*ellipse_segments//4:
                x = box.x0
            path.append_knot(BezierKnot(x,y,x+h*rx*u[1],y-h*ry*u[0],
                                       x-h*rx*u[1],y+h*ry*u[0],BezierKind.CUBIC))
    elif kind == ShapeKind.ROUNDED_RECTANGLE:
        var left = box.x0+radius
        var right = box.x1-radius
        var top = box.y0+radius
        var bottom = box.y1-radius
        var h = (4.0/3.0)*tan(_PI/(2*Float64(ellipse_segments)))
        path.append_line(left,box.y0)
        _line(path,right,box.y0)
        _corner(path,right,top,radius,0,ellipse_segments,h)
        _line(path,box.x1,bottom)
        _corner(path,right,bottom,radius,1,ellipse_segments,h)
        _line(path,left,box.y1)
        _corner(path,left,bottom,radius,2,ellipse_segments,h)
        _line(path,box.x0,top)
        _corner(path,left,top,radius,3,ellipse_segments,h)
        # Merge only the intentional closing duplicate; preserve its in handle.
        var first = path.knot(0)
        var last = path.knot(path.count()-1)
        first.in_x = last.in_x
        first.in_y = last.in_y
        path.set_knot(0,first)
        _ = path.delete_knot(path.count()-1,preserve_shape=False)
    else:
        # A polygon has the same vertices as the outer tips of a star.
        var count = polygon_sides if kind == ShapeKind.POLYGON else star_points
        var step = _PI/Float64(count)
        var twist = step*spoke_twist if kind == ShapeKind.STAR else 0.0
        var forward: Float64 = 0
        var back: Float64 = 0
        if roundness != 0:
            # Each edge spans at most 120 degrees. Its two controls stay
            # inside that angular sector, even for deep, skewed stars.
            var span = 2*step if kind == ShapeKind.POLYGON else step
            forward = roundness*(4.0/3.0)*tan((span+twist)/4)
            back = roundness*(4.0/3.0)*tan((span-twist)/4)
        for i in range(2*count):
            if kind == ShapeKind.POLYGON and i%2 != 0:
                continue
            var angle = -_PI/2+_PI*Float64(i)/Float64(count)
            var shifted = i%2 != 0 and twist != 0
            if shifted:
                angle += twist
            var r = 1.0 if i%2 == 0 else inner_ratio
            var ux: Float64 = 0
            var uy: Float64 = 0
            if i == 0:
                uy = -1
            elif not shifted and i == count:
                uy = 1
            elif not shifted and 2*i == count:
                ux = 1
            elif not shifted and 2*i == 3*count:
                ux = -1
            else:
                ux = cos(angle)
                uy = sin(angle)
            var x = cx+rx*r*ux
            var y = box.y0 if i == 0 else cy+ry*r*uy
            if roundness != 0:
                # Scale the unit tangent along both ellipse axes, using
                # the angular gap on each side of this knot independently.
                var tx = -rx*r*uy
                var ty = ry*r*ux
                var incoming = back if i%2 == 0 else forward
                var outgoing = forward if i%2 == 0 else back
                path.append_knot(BezierKnot(x,y,x-tx*incoming,y-ty*incoming,
                                            x+tx*outgoing,y+ty*outgoing,BezierKind.CUBIC))
            else:
                path.append_line(x,y)
    path.set_closed(True)
    return path^
