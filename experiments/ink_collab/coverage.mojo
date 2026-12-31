"""Separate one-pixel line coverage from full-coverage source-over math."""

from canvas import Canvas, Color as Ink, LineCap, draw_line_aa
from moxi.canvas_renderer import CanvasSceneRenderer
from moxi.geometry import Point
from moxi.raster import RasterImage
from moxi.scene import Scene
from moxi.style import Color

comptime N = 64
comptime MID = 32
comptime START = 8
comptime END = 56


def _rgba(r: Int, b: Int, a: Int) -> Int:
    return (r << 24) | (b << 8) | a


def _pixel(data: List[UInt8], x: Int, y: Int) -> Int:
    var i = (y * N + x) * 4
    return (Int(data[i]) << 24) | (Int(data[i+1]) << 16) | (Int(data[i+2]) << 8) | Int(data[i+3])


def _nearest(num: Int, den: Int) -> Int:
    return (2 * num + den) // (2 * den)


def _crossing(a: Int, canvas: Bool) -> Int:
    """Two full-coverage, equal-alpha primaries, blue over red."""
    if a == 0:
        return 0
    if canvas:
        var behind = a * (255 - a) // 255
        var total = a + behind
        return _rgba(255 * behind // total, 255 * a // total, total)
    # Use rational source-over, cancel the common factor a/255².
    var weight = 510 - a
    var blue = _nearest(255 * 255, weight)
    # Only a=60,204 put straight RGB exactly on half-byte ties. In
    # each case Float32(a/255) is above a/255, so blue rounds up and
    # the surviving red rounds down. The weights sum to 255.
    return _rgba(255 - blue, blue, _nearest(a * weight, 255))


def _reference(x: Int, y: Int, a: Int, canvas: Bool) -> Int:
    if a == 0:
        return 0
    if x == MID and y == MID:
        return _crossing(a, canvas)
    if x != MID and y != MID:
        return 0
    var t = y if x == MID else x
    if t < START or t > END:
        return 0
    var alpha = a
    if canvas and (t == START or t == END):
        # Half a unit square plus eight triangles of a radius-1/2 16-gon.
        comptime CAP = 0.8826834323650898  # 1/2 + sin(pi/8)
        alpha = Int(Float64(a) * CAP + 0.5)
    elif t == END:
        alpha = _nearest(a, 2)
    return _rgba(0, 255, alpha) if x == MID else _rgba(255, 0, alpha)


@no_inline
def _cross(a: Int) raises -> Int:
    var r = RasterImage(N, N)
    var alpha = Float32(a) / 255
    var red = Color(1, 0, 0, alpha)
    var blue = Color(0, 0, 1, alpha)
    var left = Point(START, MID)
    var right = Point(END, MID)
    var top = Point(MID, START)
    var bottom = Point(MID, END)
    if not r.stroke_line(left, right, red) or not r.stroke_line(top, bottom, blue):
        raise Error("RasterImage rejected the cross")
    var scene = Scene()
    scene.append_line(1, left, right, red, 1)
    scene.append_line(2, top, bottom, blue, 1)
    var renderer = CanvasSceneRenderer(N, N)
    renderer.render_scene(scene)
    if renderer.error_count() or renderer.fallback_count:
        raise Error("Canvas failed to draw the cross")
    var c = renderer.rgba_bytes()
    var count = 0
    for y in range(N):
        for x in range(N):
            var rp = _pixel(r.pixels, x, y)
            var cp = _pixel(c, x, y)
            if rp != _reference(x, y, a, False) or cp != _reference(x, y, a, True):
                print("alpha, x, y, actual R/C, predicted R/C", a, x, y, rp, cp,
                      _reference(x, y, a, False), _reference(x, y, a, True))
                raise Error("Pixel model disagrees")
            count += Int(rp != cp)
    return count


@no_inline
def _line(start: Point, end: Point, samples: Int = 4,
          cap: LineCap = LineCap.ROUND) raises -> List[UInt8]:
    var c = Canvas(N, N, Ink(0, 0, 0, 0))
    draw_line_aa(c, Float64(start.x), Float64(start.y), Float64(end.x),
                 Float64(end.y), Ink(255, 0, 0, 255), supersample=samples, cap=cap)
    return c.pixels.copy()


@no_inline
def _coverage(name: String, start: Point, end: Point, expected: Int, footprint: Int) raises:
    var r = RasterImage(N, N)
    var reverse = RasterImage(N, N)
    var red = Color(1, 0, 0, 1)
    if not r.stroke_line(start, end, red) or not reverse.stroke_line(end, start, red):
        raise Error("RasterImage rejected the line")
    var c = _line(start, end)
    if r.pixels != reverse.pixels or c != _line(end, start):
        raise Error("Endpoint reversal changed a line")
    if c != _line(start, end, 1) or c != _line(start, end, 8):
        raise Error("Supersampling changed the open line")
    var count = 0
    var support = 0
    var peak = 0
    for i in range(3, len(c), 4):
        var delta = abs(Int(c[i]) - Int(r.pixels[i]))
        count += Int(delta != 0)
        support += Int((c[i] == 0) != (r.pixels[i] == 0))
        peak = max(peak, delta)
    if count != expected or support != footprint:
        raise Error("Unexpected line coverage")
    print(name, "alpha mismatches, footprint mismatches, maximum alpha delta", count, support, peak)


def main() raises:
    var differences = 0
    for a in range(256):
        var count = _cross(a)
        differences += Int(_crossing(a, True) != _crossing(a, False))
        if a == 128 and count != 5:
            raise Error("Unexpected translucent cross")
    if differences != 251:
        raise Error("Unexpected compositing comparison")
    print("256 pairs matched reference tiles. Crossing pixels differing", differences)
    var left = Point(START, MID)
    var right = Point(END, MID)
    _coverage("horizontal", left, right, 2, 0)
    _coverage("half row", Point(8, 32.5), Point(56, 32.5), 98, 0)
    _coverage("diagonal", Point(8, 8), Point(56, 56), 145, 96)
    _coverage("shallow", Point(8, 24), Point(56, 40), 113, 32)
    _coverage("clipped", Point(-8, 32), Point(72, 32), 1, 0)
    var r = RasterImage(N, N)
    if not r.stroke_line(left, right, Color(1, 0, 0, 1)):
        raise Error("Invalid control")
    if r.pixels != _line(Point(7.5, 32), right, cap=LineCap.BUTT):
        raise Error("Asymmetric butt control mismatch")
    print("Shifted butt-cap control matched exactly")
    var half = Point(8, 32.5)
    var far = Point(56, 32.5)
    var round_caps = _line(half, far)
    var butt = _line(half, far, cap=LineCap.BUTT)
    r.reset(N, N)
    if not r.stroke_line(half, far, Color(1, 0, 0, 1)):
        raise Error("Invalid half-row control")
    for y in range(32, 34):
        print("Midpoint alpha for y, RasterImage, Canvas round, Canvas butt", y,
              _pixel(r.pixels, MID, y) & 255, _pixel(round_caps, MID, y) & 255,
              _pixel(butt, MID, y) & 255)
