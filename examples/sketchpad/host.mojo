from std.math import sqrt
from std.memory import ArcPointer
from moxi import App, WindowConfig, Rect, Scene, Point, Color
from moxi.scene_text import SceneTextStyle
from moxi.event import NONE_KIND
from moxi.constraint_layout import ConstraintRegion
from moxi.geometry import Size
from moxi.desktop import (
    DesktopWindow, DesktopRenderer, DesktopCanvasSceneRenderer,
    add_menu_command, enable_menu_command,
)
from geometry import Hit, HitKind, VertexKind
from editor import *


# Black-rimmed, open markers follow the guide's construction drawings.
comptime POINT_RADIUS: Float32 = 8
comptime SELECTION_RADIUS: Float32 = 11
comptime LABEL_SIZE: Float32 = 32


def dot(mut scene: Scene, p: Point, radius: Float32, color: Color):
    scene.append_rounded_rect(
        0, Rect(p.x - radius, p.y - radius, 2 * radius, 2 * radius), color, radius
    )


def position(s: Sketch, bounds: Rect, index: Int) -> Point:
    var p = s.geo.point(index)
    return Point(bounds.x + p.x, bounds.y + p.y)


def draw(s: Sketch, bounds: Rect) -> Scene:
    var scene = Scene()
    scene.append_rounded_rect(0, bounds, PAPER, 0)
    for i in range(len(s.geo.edges)):
        var e = s.geo.edges[i]
        var selected = s.geo.is_selected(Hit(HitKind.EDGE, i))
        scene.append_line(
            0,
            position(s, bounds, e.a),
            position(s, bounds, e.b),
            ACCENT if selected else INK,
            Float32(2.8 if selected else 1.35),
        )
    var snap = Hit(HitKind.NONE, -1)
    if (s.held or s.awaiting_endpoint) and s.tool == SEGMENT:
        snap = s.geo.hit_test(s.current.x, s.current.y)
        var start = Point(bounds.x + s.start.x, bounds.y + s.start.y)
        var end = Point(bounds.x + s.current.x, bounds.y + s.current.y)
        if s.target.kind == HitKind.POINT:
            start = position(s, bounds, s.target.index)
        if snap.kind == HitKind.POINT:
            end = position(s, bounds, snap.index)
        scene.append_line(0, start, end, ACCENT, 1.5)
        dot(scene, start, POINT_RADIUS, ACCENT)
    var center = Point(0, 0)
    for j in range(len(s.geo.vertices)):
        var q = position(s, bounds, j)
        center.x += q.x / Float32(len(s.geo.vertices))
        center.y += q.y / Float32(len(s.geo.vertices))
    for i in range(len(s.geo.vertices)):
        var p = position(s, bounds, i)
        var hit = Hit(HitKind.POINT, i)
        if s.geo.is_selected(hit) or snap == hit:
            dot(scene, p, SELECTION_RADIUS, ACCENT)
        dot(scene, p, POINT_RADIUS, INK)
        dot(scene, p, POINT_RADIUS - 1.4, PAPER)
        var label = s.geo.point_label(i)
        if label != "":
            var dx = p.x - center.x
            var dy = p.y - center.y
            ref v = s.geo.vertices[i]
            if v.kind == VertexKind.MIDPOINT:
                var a = position(s, bounds, v.source_a)
                var b = position(s, bounds, v.source_b)
                # Choose the edge normal pointing away from the sketch center.
                var nx = a.y - b.y
                var ny = b.x - a.x
                var sign: Float32 = -1 if nx * dx + ny * dy < 0 else 1
                dx = nx * sign
                dy = ny * sign
            var length = max(Float32(1), sqrt(dx * dx + dy * dy))
            var x = p.x + 28 * dx / length - 10
            var y = p.y + 28 * dy / length - 21
            # Keep the tour's single-letter labels inside a narrowed canvas.
            # Offset vertically as well to clear the point and its two lines.
            if x < bounds.x or x + 0.75 * LABEL_SIZE > bounds.x + bounds.width:
                x = p.x + 14 if x < bounds.x else p.x - 38
                y = p.y + 18 if dy >= 0 else p.y - 60
            y = max(bounds.y, min(y, bounds.y + bounds.height - 42))
            var label_box = Rect(x, y, 80, 42)
            scene.append_text_styled(0, label, label_box, INK, SceneTextStyle("system-ui", LABEL_SIZE))
    return scene^


struct Host:
    var app: App[Sketch]
    var layout: ConstraintRegion
    var solved_model: ArcPointer[Int]
    var solved_size: Size
    var paint: DesktopRenderer
    var graph: DesktopCanvasSceneRenderer

    def __init__(out self, mut window: DesktopWindow) raises:
        var config = WindowConfig("Untitled Sketch", 820, 560)
        config.set_min_size(560, 400)
        window.open(config)
        var size = window.size()
        self.app = App[Sketch](Sketch(), Rect(0, 0, size.width, size.height))
        self.layout = ConstraintRegion()
        self.solved_model = ArcPointer(0)
        self.solved_size = Size(-1, -1)
        self.paint = DesktopRenderer(present_on_end_frame=False)
        self.graph = DesktopCanvasSceneRenderer()
        add_menu_command("Display", "Show Labels", LABELS)
        add_menu_command("Construct", "Midpoints", MIDPOINTS)
        add_menu_command("Construct", "Segments", SEGMENTS)

    def render(mut self, mut window: DesktopWindow) raises:
        self.solve()
        self.app.render(self.paint)
        var bounds = self.app.view.bounds_for(CANVAS)
        var scene = draw(self.app.component, bounds)
        self.graph.set_clip(bounds)
        self.graph.begin_scene()
        for i in range(scene.count()):
            self.graph.draw_scene_command(scene.command(i))
        self.graph.end_scene()
        window.present()
        ref g = self.app.component.geo
        enable_menu_command(MIDPOINTS, g.can_midpoint())
        enable_menu_command(SEGMENTS, g.can_polygon())
        enable_menu_command(LABELS, g.can_label())

    def solve(mut self) raises:
        var bounds = self.app.view.bounds_for(CANVAS)
        var size = Size(bounds.width, bounds.height)
        if (self.solved_model.ptr() == self.app.component.geo.model_identity.ptr()
                and size.width == self.solved_size.width
                and size.height == self.solved_size.height):
            return
        self.app.component.geo.solve(self.layout, size)
        self.solved_model = self.app.component.geo.model_identity
        self.solved_size = size

    def drain(mut self, mut window: DesktopWindow) raises:
        window.pump()
        var changed = False
        var event = window.poll_event()
        while event.kind != NONE_KIND:
            changed = self.app.dispatch(event) or changed
            # A following event must hit-test the coordinates just published by
            # this event, even when several native events share one drain.
            self.solve()
            event = window.poll_event()
        if changed:
            self.render(window)
