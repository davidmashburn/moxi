"""Dense Duet pages. Compare each redraw with the original 285208cc renderer."""

from std.math import sin
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi.canvas_renderer import CanvasSceneRenderer
from moxi.geometry import Rect
from moxi.raster import RasterImage
from moxi.scene import Scene, SCENE_LINE
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark, Studio
from duet import Duet, SIDE, FIRST, SECOND, SYNC, UNDO, REDO, TEAL, VIOLET
from duet_view import _bitmap, _stroke, _WHITE, _DENSITY, BRUSH_WIDTH, VECTOR_LIMIT

comptime APPEND = 0
comptime COLLAPSE = 1
comptime ROUND_LINES = 2
comptime EDGE = SIDE * _DENSITY


def _between(a: InkVertex, b: InkVertex, c: InkVertex) -> Bool:
    var u = b.x - a.x
    var v = b.y - a.y
    var x = c.x - b.x
    var y = c.y - b.y
    return (a.width == b.width and b.width == c.width and u*y == v*x
            and u*x + v*y >= 0)


@no_inline
def _render(book: Studio, mode: Int, prior: RasterImage, start: Int) raises -> RasterImage:
    var renderer = CanvasSceneRenderer(EDGE, EDGE, _WHITE)
    var page = Rect(0, 0, EDGE, EDGE)
    renderer.begin_scene()
    if start:
        # Experimental stand-in for a renderer that can begin from its
        # previous opaque RGBA output. No transforms, layers or open clips.
        assert_equal(prior.width, EDGE)
        assert_equal(prior.height, EDGE)
        assert_equal(len(prior.pixels), EDGE * EDGE * 4)
        renderer.canvas.pixels = prior.pixels.copy()
    for i in range(start, len(book.marks)):
        ref mark = book.marks[i]
        var chunk = Scene()
        if mode == COLLAPSE:
            var out_points = List[InkVertex]()
            for p in mark.points:
                var n = len(out_points)
                if n >= 2 and _between(out_points[n-2], out_points[n-1], p):
                    out_points[n-1] = p
                else:
                    out_points.append(p)
            _stroke(chunk, i, page, out_points, mark.color, _DENSITY)
        else:
            _stroke(chunk, i, page, mark.points, mark.color, _DENSITY)
        for command in chunk.commands:
            if mode != ROUND_LINES or len(mark.points) == 1 or command.kind == SCENE_LINE:
                renderer.draw_scene_command(command)
    renderer.end_scene()
    assert_true(renderer.error_count() == 0 and renderer.fallback_count == 0)
    var result = RasterImage()
    result.width = EDGE
    result.height = EDGE
    result.pixels = renderer.rgba_bytes()
    return result^


def _prefix(a: Studio, b: Studio) -> Bool:
    if len(a.marks) > len(b.marks):
        return False
    for i in range(len(a.marks)):
        ref left = a.marks[i]
        ref right = b.marks[i]
        if left.color != right.color or len(left.points) != len(right.points):
            return False
        for j in range(len(left.points)):
            var p = left.points[j]
            var q = right.points[j]
            if p.x != q.x or p.y != q.y or p.width != q.width:
                return False
    return True


struct _Slot(Movable):
    var book: Studio
    var image: RasterImage

    def __init__(out self):
        self.book = Studio()
        self.image = RasterImage()


struct _Pair:
    var slots: List[_Slot]
    var which: List[Int]

    def __init__(out self):
        self.slots = [_Slot(), _Slot()]
        self.which = [-1, -1]

    @no_inline
    def prepare(mut self, app: Duet, artist: Int) raises -> Int:
        """Count redrawn marks. Protect the other visible pane, even offline."""
        var book = app.picture(artist)
        var best = 0
        var start = 0
        for i in range(2):
            ref old = self.slots[i].book
            if len(old.marks) > start and _prefix(old, book):
                start = len(old.marks)
                best = i
        var count = len(book.marks)
        if start == count:
            self.which[artist] = best
            return 0
        var target = Int(self.which[1 - artist] == 0)
        var image = _render(book, APPEND, self.slots[best].image, start)
        self.slots[target].image = image^
        self.slots[target].book = book^
        self.which[artist] = target
        return count - start


@no_inline
def _compare(mut pair: _Pair, app: Duet, label: String, expected: Int) raises:
    var started = perf_counter_ns()
    var a = _bitmap(app.picture(FIRST))
    var b = _bitmap(app.picture(SECOND))
    var split = perf_counter_ns()
    var left = pair.prepare(app, FIRST)
    var right = pair.prepare(app, SECOND)
    var done = perf_counter_ns()
    assert_true(pair.slots[pair.which[FIRST]].image.pixels == a.pixels)
    assert_true(pair.slots[pair.which[SECOND]].image.pixels == b.pixels)
    print(label, "us", (split-started)//1000, (done-split)//1000, "redrawn", left, right)
    if expected >= 0:
        assert_equal(left + right, expected)


def _row(y: Int, count: Int, wave: Bool, color: Int) -> Mark:
    var points = List[InkVertex]()
    for i in range(count):
        var offset = 14 * sin(Float64(i) / 49) if wave else Float64(0)
        points.append(InkVertex(20 + Float64(i) / 4, Float64(y) + offset, BRUSH_WIDTH))
    return Mark(points^, UInt32(color))


def _dot(y: Int) -> Mark:
    return Mark([InkVertex(55, Float64(y), BRUSH_WIDTH)], UInt32(VIOLET))


@no_inline
def _history() raises:
    var app = Duet()
    var pair = _Pair()
    for i in range(9):
        app.draw(FIRST, _row(24 + i*40, 1024, i%2 != 0, TEAL))
    app.draw(SECOND, _dot(55))
    app.act(FIRST, SYNC, 0)
    assert_true(app.linked and 9*1024 > VECTOR_LIMIT)
    _compare(pair, app, "initial", 10)
    app.draw(FIRST, _row(60, 145, True, TEAL))
    _compare(pair, app, "append", 1)
    app.act(FIRST, UNDO, 0)
    _compare(pair, app, "undo", 0)
    app.act(FIRST, REDO, 0)
    _compare(pair, app, "redo", 0)
    app.act(FIRST, SYNC, 0)
    assert_true(not app.linked)
    app.draw(SECOND, _dot(97))
    _compare(pair, app, "offline", 1)
    app.act(SECOND, UNDO, 0)
    app.draw(SECOND, _dot(142))
    _compare(pair, app, "replace", 1)
    app.draw(FIRST, _row(145, 300, True, TEAL))
    _compare(pair, app, "overlap", 1)
    app.act(FIRST, SYNC, 0)
    assert_true(app.linked)
    _compare(pair, app, "merge", 1)
    app.act(FIRST, UNDO, 0)
    _compare(pair, app, "undo merged", -1)
    # Retreat beyond both retained snapshots. Replaying a suffix would
    # leave stale ink when earlier strokes disappear.
    app.act(FIRST, UNDO, 0)
    _compare(pair, app, "evicted", 11)


def _differences(a: RasterImage, b: RasterImage) raises -> Int:
    assert_equal(len(a.pixels), len(b.pixels))
    var count = 0
    for i in range(EDGE*EDGE):
        for c in range(4):
            if a.pixels[i*4+c] != b.pixels[i*4+c]:
                count += 1
                break
    return count


@no_inline
def _probe(label: String, book: Studio, unchanged: Bool) raises:
    var t = perf_counter_ns()
    var fresh = _bitmap(book)
    var u = perf_counter_ns()
    var linear = _render(book, COLLAPSE, RasterImage(), 0)
    var v = perf_counter_ns()
    var round = _render(book, ROUND_LINES, RasterImage(), 0)
    var w = perf_counter_ns()
    var a = _differences(fresh, linear)
    var b = _differences(fresh, round)
    print(label, "us", (u-t)//1000, (v-u)//1000, (w-v)//1000, "changed pixels", a, b)
    if unchanged:
        assert_true(a == 0 and b == 0)


@no_inline
def _geometry() raises:
    for wave in [False, True]:
        var book = Studio()
        for i in range(9):
            book.append_mark(_row(20+i*40, 1024, wave, TEAL))
        _probe("wave" if wave else "straight", book, False)
    var taps = Studio()
    taps.append_mark(_dot(55))
    _probe("tap", taps, True)
    taps.append_mark(Mark([InkVertex(56, 55, 8), InkVertex(56, 55, 8),
                           InkVertex(56, 55, 8)], UInt32(TEAL)))
    _probe("duplicates", taps, False)
    var corner = Studio()
    corner.append_mark(Mark([InkVertex(0, 0, 8), InkVertex(40, 20, 8),
                             InkVertex(80, 40, 8), InkVertex(80, 0, 8)], UInt32(TEAL)))
    corner.append_mark(Mark([InkVertex(80, 0, 8), InkVertex(0, 40, 8)], UInt32(VIOLET)))
    _probe("edges and corners", corner, False)


def main() raises:
    _geometry()
    _history()
    print("PASS exact pairs")
