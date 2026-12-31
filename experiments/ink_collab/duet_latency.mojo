"""Compare redraws of the same model during and after a local brush gesture."""

from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi.accessibility import AccessibilitySnapshot
from moxi.event import Event, PointerEvent, POINTER_DOWN_KIND, DRAG_UPDATE_KIND, POINTER_CANCEL_KIND
from moxi.frame import FramePacket, SurfaceMetrics
from moxi.geometry import Size, Point
from moxi.palette import Color
from moxi.scene import SCENE_BITMAP, SCENE_LINE
from moxi_vector.studio import Mark
from moxi_vector.ink import InkVertex
from duet import Duet, FIRST, SECOND, SYNC, REFLECT, ACCEPT, UNDO, REDO, TEAL, VIOLET
from duet_view import DuetView, WIDTH, HEIGHT, PAPER_X, PAPER_Y, BRUSH_WIDTH, FRESH, GEOMETRY, REVISION


def _equal(a: Color, b: Color) -> Bool:
    return a.red == b.red and a.green == b.green and a.blue == b.blue and a.alpha == b.alpha


@no_inline
def _compare(a: FramePacket, b: FramePacket) raises -> Int:
    assert_equal(a.scene.count(), b.scene.count())
    var images = 0
    var checksum = 0
    for i in range(a.scene.count()):
        ref p = a.scene.commands[i]
        ref q = b.scene.commands[i]
        if (p.id != q.id or p.kind != q.kind or p.bounds.x != q.bounds.x
                or p.bounds.y != q.bounds.y or p.bounds.width != q.bounds.width
                or p.bounds.height != q.bounds.height or p.text != q.text
                or p.stroke_width != q.stroke_width or p.corner_radius != q.corner_radius
                or not _equal(p.fill, q.fill) or not _equal(p.stroke, q.stroke)):
            raise Error("Scene mismatch")
        if p.kind == SCENE_LINE:
            assert_true(p.point_start.x == q.point_start.x and p.point_start.y == q.point_start.y
                        and p.point_end.x == q.point_end.x and p.point_end.y == q.point_end.y)
        if p.kind == SCENE_BITMAP:
            images += 1
            assert_equal(len(p.raster.pixels), 800 * 800 * 4)
            assert_true(p.raster.pixels == q.raster.pixels)
            for byte in p.raster.pixels:
                checksum += Int(byte) * images
    assert_equal(images, 2)
    return checksum


@no_inline
def _timed(mut view: DuetView, app: Duet, mut ns: Int) raises -> FramePacket:
    var metrics = SurfaceMetrics(Size(WIDTH, HEIGHT))
    var start = perf_counter_ns()
    var result = view.frame(app, metrics)
    ns = Int(perf_counter_ns() - start)
    return result^


struct Run:
    var views: List[DuetView]
    var samples: List[List[Int]]
    var checks: Int

    def __init__(out self):
        self.views = [DuetView(), DuetView(), DuetView()]
        self.samples = List[List[Int]]()
        for mode in [FRESH, GEOMETRY, REVISION]:
            self.views[mode].mode = mode
            self.samples.append(List[Int]())
        self.checks = 0

    @no_inline
    def check(mut self, app: Duet, label: String, exact: Int, revised: Int, timed: Bool = False) raises -> Int:
        var before = [self.views[FRESH].renders, self.views[GEOMETRY].renders, self.views[REVISION].renders]
        var ns = [0, 0, 0]
        var packets = List[FramePacket]()
        var shift = self.checks % 3
        for i in range(3):
            var mode = (shift + i) % 3
            packets.append(_timed(self.views[mode], app, ns[mode]))
        var checksum = _compare(packets[0], packets[1])
        assert_equal(checksum, _compare(packets[0], packets[2]))
        var expected = [2, exact, revised]
        for mode in range(3):
            assert_equal(self.views[mode].renders - before[mode], expected[mode])
            if timed:
                self.samples[mode].append(ns[mode])
        self.checks += 1
        print(label, "us", ns[0] // 1000, ns[1] // 1000, ns[2] // 1000, "checksum", checksum)
        return checksum

    @no_inline
    def point(mut self, mut app: Duet, kind: Int, i: Int) raises:
        var p = Point(Float32(PAPER_X + 20 + i), Float32(PAPER_Y + 100 + i % 37))
        var event = Event(PointerEvent(kind, p))
        var ax = AccessibilitySnapshot()
        for mode in range(3):
            assert_true(self.views[mode].respond(app, event, ax))


@no_inline
def _seed(mut app: Duet) raises:
    for i in range(9):
        var points = List[InkVertex]()
        for j in range(1024):
            var x = 16.0 + Float64(j) / 4
            var y = Float64(20 + i * 40) + Float64(abs(j % 128 - 64)) / 4
            points.append(InkVertex(x, y, BRUSH_WIDTH))
        app.draw(FIRST, Mark(points^, UInt32(TEAL)))
    app.draw(SECOND, Mark([InkVertex(356, 22, BRUSH_WIDTH)], UInt32(VIOLET)))
    app.act(FIRST, SYNC, 0)
    assert_true(app.linked)


@no_inline
def _drag(mut trial: Run, mut app: Duet) raises:
    var initial = trial.check(app, "linked", 2, 2)
    trial.point(app, POINTER_DOWN_KIND, 0)
    for i in range(1, 145):
        trial.point(app, DRAG_UPDATE_KIND, i)
        if i % 24 == 0:
            assert_equal(trial.check(app, "drag", 0, 0, True), initial)
    trial.point(app, POINTER_CANCEL_KIND, 0)
    for mode in range(3):
        ref times = trial.samples[mode]
        for i in range(1, len(times)):
            var j = i
            while j and times[j] < times[j-1]:
                var prev = times[j]
                times[j] = times[j-1]
                times[j-1] = prev
                j -= 1
        print("mode", mode, "drag min/median/max us", times[0] // 1000,
              (times[2] + times[3]) // 2000, times[5] // 1000)


@no_inline
def _history(mut trial: Run, mut app: Duet) raises:
    app.act(FIRST, REFLECT, 0)
    var ticket = app.ticket(FIRST)
    assert_true(ticket > 0)
    assert_equal(app.ticket(SECOND), 0)
    var before = trial.check(app, "private", 0, 0)
    app.act(FIRST, ACCEPT, ticket)
    var after = trial.check(app, "accept", 2, 2)
    assert_true(before != after)
    app.act(FIRST, UNDO, 0)
    assert_equal(trial.check(app, "undo", 2, 2), before)
    app.act(FIRST, REDO, 0)
    assert_equal(trial.check(app, "redo", 2, 2), after)
    app.act(FIRST, SYNC, 0)
    assert_equal(trial.check(app, "pause", 0, 0), after)
    app.draw(SECOND, Mark([InkVertex(360, 60, BRUSH_WIDTH)], UInt32(VIOLET)))
    var old = trial.check(app, "offline", 1, 1)
    # Same count after a local branch. A key based on mark count would fail.
    app.act(SECOND, UNDO, 0)
    app.draw(SECOND, Mark([InkVertex(360, 130, BRUSH_WIDTH)], UInt32(VIOLET)))
    _ = trial.check(app, "replace", 1, 1)
    app.act(FIRST, SYNC, 0)
    assert_true(trial.check(app, "merge", 1, 2) != old)


def main() raises:
    var app = Duet()
    _seed(app)
    var trial = Run()
    _drag(trial, app)
    _history(trial, app)
    print("PASS frames", trial.checks, "bitmap renders", trial.views[FRESH].renders,
          trial.views[GEOMETRY].renders, trial.views[REVISION].renders)
