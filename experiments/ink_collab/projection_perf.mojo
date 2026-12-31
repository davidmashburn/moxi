"""Measure the first 21 native replay steps without window or storage costs."""

from std.sys import argv
from std.time import perf_counter_ns
from moxi.canvas_renderer import CanvasSceneRenderer
from moxi.raster import RasterImage
from moxi.scene import Scene
from ymo.binary import bytes_equal
from moth import project_moth
from moth_scene import draw_moth, moth_bitmap
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB
from workspace import (
    Workspace, A_LEFT, A_RIGHT, A_UNDO, B_LEFT, B_RIGHT, B_UNDO,
    LINK, SUGGEST, CONFIRM, DISCARD, REFRESH, RESTORE_LEFT, KEEP,
)


comptime SCALE = Float32(0.60)
comptime WIDTH = 501
comptime HEIGHT = 626
comptime CAPACITY = 4
comptime RUNS = 7
comptime FIRST_ONLY = "first"


@fieldwise_init
struct Fills(ImplicitlyCopyable):
    var left: Int
    var right: Int

    def same(self, other: Self) -> Bool:
        return self.left == other.left and self.right == other.right


@no_inline
def _trace() raises -> List[Fills]:
    var steps = [A_LEFT, B_RIGHT, LINK, SUGGEST, B_LEFT, REFRESH, DISCARD,
                 SUGGEST, CONFIRM, A_UNDO, LINK, B_LEFT, B_UNDO,
                 A_LEFT, A_RIGHT, B_LEFT, B_RIGHT, LINK, RESTORE_LEFT, KEEP, A_UNDO]
    var w = Workspace()
    var trace = List[Fills]()
    for i in range(len(steps) + 1):
        if i:
            var shown = w.a.pending
            var generation = w.generation
            w.dispatch(steps[i - 1], shown, generation)
        trace.append(Fills(w.a.suggested if w.preview else w.a.replica.color(LEFT_WING),
                           w.a.replica.color(RIGHT_WING)))
        trace.append(Fills(w.b.replica.color(LEFT_WING), w.b.replica.color(RIGHT_WING)))
    return trace^


@no_inline
def _render(svg: String, key: Fills) raises -> RasterImage:
    return moth_bitmap(project_moth(svg, key.left, key.right), SCALE)


def _check(image: RasterImage) raises:
    if image.width != WIDTH or image.height != HEIGHT or len(image.pixels) != 4 * WIDTH * HEIGHT:
        raise Error("Unexpected backing dimensions")


@no_inline
def _stages(svg: String, key: Fills) raises:
    var start = Int(perf_counter_ns())
    var projected = project_moth(svg, key.left, key.right)
    var projected_at = Int(perf_counter_ns())
    var scene = Scene()
    draw_moth(scene, projected, 0, 0, SCALE)
    var drawn_at = Int(perf_counter_ns())
    var renderer = CanvasSceneRenderer(WIDTH, HEIGHT)
    renderer.render_scene(scene)
    var rendered_at = Int(perf_counter_ns())
    var pixels = renderer.rgba_bytes()
    var ended = Int(perf_counter_ns())
    if scene.count() != 19 or renderer.error_count() or renderer.fallback_count:
        raise Error("Moth rendering failed")
    var begin_full = Int(perf_counter_ns())
    var full = _render(svg, key)
    var elapsed = Int(perf_counter_ns()) - begin_full
    _check(full)
    if not bytes_equal(full.pixels, pixels):
        raise Error("Stage renderer differs from moth_bitmap")
    print("stages_us", (projected_at - start) // 1000, (drawn_at - projected_at) // 1000,
          (rendered_at - drawn_at) // 1000, (ended - rendered_at) // 1000, elapsed // 1000)


struct Pane(ImplicitlyCopyable):
    var fills: Fills
    var image: RasterImage

    def __init__(out self):
        self.fills = Fills(-1, -1)
        self.image = RasterImage()


struct Previews:
    # Each instance belongs to one immutable fixture, scale and renderer.
    var panes: List[Pane]
    var entries: List[Pane]
    var replaced: Int
    var capacity: Int
    var renders: Int
    var hits: Int
    var elapsed: Int

    def __init__(out self, capacity: Int):
        self.panes = [Pane(), Pane()]
        self.entries = List[Pane](capacity=capacity)
        self.replaced = 0
        self.capacity = capacity
        self.renders = 0
        self.hits = 0
        self.elapsed = 0

    @no_inline
    def show(mut self, svg: String, i: Int, key: Fills) raises:
        var start = Int(perf_counter_ns())
        if not self.panes[i].fills.same(key):
            self.panes[i].fills = key
            for entry in self.entries:
                if entry.fills.same(key):
                    self.panes[i].image = entry.image.copy()
                    self.hits += 1
                    self.elapsed += Int(perf_counter_ns()) - start
                    return
            self.panes[i].image = _render(svg, key)
            self.renders += 1
            if self.capacity:
                if len(self.entries) < self.capacity:
                    self.entries.append(self.panes[i].copy())
                else:
                    self.entries[self.replaced] = self.panes[i].copy()
                    self.replaced = (self.replaced + 1) % self.capacity
        self.elapsed += Int(perf_counter_ns()) - start


@no_inline
def _compare(svg: String, trace: List[Fills], reversed_order: Bool) raises:
    var baseline = Previews(0)
    var cached = Previews(CAPACITY)
    for index in range(len(trace)):
        var i = index % 2
        if reversed_order:
            cached.show(svg, i, trace[index])
        baseline.show(svg, i, trace[index])
        if not reversed_order:
            cached.show(svg, i, trace[index])
        _check(baseline.panes[i].image)
        _check(cached.panes[i].image)
        if not bytes_equal(baseline.panes[i].image.pixels, cached.panes[i].image.pixels):
            raise Error(String("Different pixels at pane sample ", index))
    if cached.renders + cached.hits != baseline.renders or cached.hits == 0:
        raise Error("Invalid cache comparison")
    print("replay", len(trace), baseline.renders, cached.renders, cached.hits,
          baseline.elapsed // 1000, cached.elapsed // 1000)


def main() raises:
    var svg = String("")
    with open("examples/vector_editor/fixtures/moth.svg", "r") as file:
        svg = file.read()
    var gold = Fills(DEFAULT_RGB, DEFAULT_RGB)
    if len(argv()) > 1 and argv()[1] == FIRST_ONLY:
        var start = Int(perf_counter_ns())
        var image = _render(svg, gold)
        var elapsed = Int(perf_counter_ns()) - start
        _check(image)
        print("first_us", elapsed // 1000, "rgba_bytes", len(image.pixels))
        return
    # First staged pass starts before building the workspace or warming Canvas.
    _stages(svg, gold)
    for _ in range(RUNS):
        _stages(svg, gold)
    var trace = _trace()
    for run in range(RUNS):
        _compare(svg, trace, run % 2 == 1)
