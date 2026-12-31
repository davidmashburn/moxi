"""Two pen paths for the optional butterfly example and native pointer replay."""

from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark
from duet import Duet, FIRST, SECOND, TEAL, VIOLET


def _arc(mut points: List[InkVertex], ax: Float64, ay: Float64, bx: Float64,
         by: Float64, x: Float64, y: Float64):
    var start = points[len(points) - 1]
    for i in range(1, 19):
        var t = Float64(i) / 18
        var u = 1 - t
        points.append(InkVertex(
            u*u*u*start.x + 3*u*u*t*ax + 3*u*t*t*bx + t*t*t*x,
            u*u*u*start.y + 3*u*u*t*ay + 3*u*t*t*by + t*t*t*y, start.width,
        ))


def wing(width: Float64) -> Mark:
    var p: List[InkVertex] = [InkVertex(182, 182, width)]
    _arc(p, 151, 99, 48, 51, 45, 111)
    _arc(p, 42, 163, 83, 203, 123, 214)
    _arc(p, 64, 217, 60, 303, 107, 313)
    _arc(p, 148, 324, 182, 269, 182, 222)
    _arc(p, 182, 201, 159, 195, 137, 182)
    _arc(p, 87, 153, 93, 120, 120, 142)
    _arc(p, 133, 152, 136, 161, 138, 165)
    return Mark(p^, UInt32(TEAL))


def body(width: Float64) -> Mark:
    var p: List[InkVertex] = [InkVertex(158, 88, width)]
    _arc(p, 155, 62, 190, 93, 197, 145)
    _arc(p, 204, 185, 217, 278, 200, 278)
    _arc(p, 183, 278, 196, 185, 203, 145)
    _arc(p, 210, 93, 245, 62, 242, 88)
    return Mark(p^, UInt32(VIOLET))


def example(mut app: Duet, width: Float64) raises:
    app.draw(FIRST, wing(width))
    app.draw(SECOND, body(width))
