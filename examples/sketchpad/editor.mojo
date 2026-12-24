from std.memory import ArcPointer
from moxi import Component, ColumnView, Event, Rect, Point, Style, Color
from moxi.event import *
from geometry import Geometry, Hit, HitKind, Point as VertexPoint

comptime CANVAS = 50
comptime ARROW = 101
comptime SEGMENT = 102
comptime MIDPOINTS = 103
comptime SEGMENTS = 104
comptime LABELS = 105
comptime INK = Color(0.13, 0.14, 0.16, 1)
comptime PAPER = Color(1, 1, 1, 1)
comptime ACCENT = Color(0.13, 0.34, 0.62, 1)


struct Sketch(Component):
    var geo: Geometry
    var tool: Int
    var awaiting_endpoint: Bool
    var held: Bool
    var moved: Bool
    var start: Point
    var current: Point
    var target: Hit
    var press_points: ArcPointer[List[VertexPoint]]

    def __init__(out self):
        self.geo = Geometry()
        self.awaiting_endpoint = False
        self.tool = ARROW
        self.held = False
        self.moved = False
        self.start = Point(0, 0)
        self.current = self.start
        self.target = Hit(HitKind.NONE, -1)
        self.press_points = ArcPointer(List[VertexPoint]())

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 8, 4)
        var h = bounds.height - 44
        view.set_surface_style(Style(Color(0.93, 0.93, 0.92, 1), INK, 0, 13))
        var row = view.add_row(1, 0, h, 0, 6)
        var tools = view.add_column_to(row, 2, h, 0, 3)
        view.set_preferred_width(tools, 90)
        view.add_button_to(tools, ARROW, "↖  Arrow", 32)
        view.add_button_to(tools, SEGMENT, "╱  Segment", 32)
        view.set_style(ARROW, Style(PAPER, INK, 4, 13))
        view.set_style(SEGMENT, Style(PAPER, INK, 4, 13))
        view.set_style(self.tool, Style(ACCENT, PAPER, 4, 13))
        view.add_canvas_to(row, CANVAS, "Sketch plane", h)
        var status = String("Arrow   ·   Click objects in order to select. Drag to move.")
        if self.tool == SEGMENT:
            status = "Segment   ·   Drag or click two endpoints."
            if self.awaiting_endpoint:
                status = "Segment   ·   Click the second endpoint, or press Escape to cancel."
        if len(self.geo.selection) > 0:
            status += String("     |     Selected: ", len(self.geo.selection))
        view.add_label(3, status, 24)
        view.set_text_color(3, INK)
        view.set_action(ARROW, ARROW)
        view.set_action(SEGMENT, SEGMENT)
        view.layout()
        return view^

    def command(mut self, id: Int) -> Bool:
        if id == MIDPOINTS:
            return self.geo.midpoint()
        if id == SEGMENTS:
            return self.geo.polygon()
        if id == LABELS and self.geo.can_label():
            self.geo.show_selected_labels()
            return True
        if id == ARROW or id == SEGMENT:
            self.awaiting_endpoint = False
            self.tool = id
            self.held = False
            return True
        return False

    def intercepts_pointer(self, event: Event) -> Bool:
        return self.held

    def endpoint(mut self, p: Point, hit: Hit) -> Int:
        if hit.kind == HitKind.POINT:
            return hit.index
        return self.geo.add_point(p.x, p.y)

    def motion(mut self, p: Point):
        if not self.moved and abs(p.x - self.start.x) + abs(p.y - self.start.y) < 3:
            return
        if self.tool == ARROW and self.target.kind != HitKind.NONE:
            if not self.moved and not self.geo.is_selected(self.target):
                self.geo.select(self.target)
            _ = self.geo.translate_selection(
                p.x - self.current.x, p.y - self.current.y,
                rebase=not self.moved, origins=self.press_points[],
            )
        self.moved = True
        self.current = p

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if (
            event.kind == ACTION_KIND
            or (event.kind == CLICK_KIND and not self.held)
            or (event.kind == KEY_DOWN_KIND and (event.key == KEY_ENTER or event.key == KEY_SPACE))
        ):
            return self.command(event.target)
        if event.kind == KEY_DOWN_KIND and event.key == KEY_ESCAPE:
            self.awaiting_endpoint = False
            self.held = False
            self.geo.clear_selection()
            return True
        var canvas = view.bounds_for(CANVAS)
        var p = Point(event.position.x - canvas.x, event.position.y - canvas.y)
        if event.kind == POINTER_DOWN_KIND and event.target == CANVAS:
            self.held = True
            self.moved = False
            self.current = p
            if not self.awaiting_endpoint:
                self.start = p
                self.target = self.geo.hit_test(p.x, p.y)
                # A resize can clamp vertices before the first drag sample.
                # Anchor that sample to the points visible at press time.
                if self.tool == ARROW and self.target.kind != HitKind.NONE:
                    self.press_points = ArcPointer(self.geo.positions())
            return True
        if self.awaiting_endpoint and event.kind == POINTER_MOVE_KIND:
            self.current = p
            return True
        if not self.held:
            return False
        if event.kind == POINTER_CANCEL_KIND:
            self.held = False
            return True
        if (
            event.kind == POINTER_MOVE_KIND
            or event.kind == DRAG_BEGIN_KIND
            or event.kind == DRAG_UPDATE_KIND
        ):
            self.motion(p)
            return True
        if event.kind == CLICK_KIND or event.kind == POINTER_UP_KIND or event.kind == DROP_KIND:
            self.motion(p)
            self.held = False
            if self.tool == SEGMENT and canvas.contains(event.position):
                if not self.moved and not self.awaiting_endpoint:
                    self.awaiting_endpoint = True
                    return True
                self.awaiting_endpoint = False
                var end_hit = self.geo.hit_test(p.x, p.y)
                if self.target.kind == HitKind.POINT and self.target == end_hit:
                    return True
                if abs(p.x - self.start.x) + abs(p.y - self.start.y) < 3:
                    return True
                var start = self.start
                var start_hit = self.target
                var a = self.endpoint(start, start_hit)
                var b = self.endpoint(p, end_hit)
                if a != b:
                    var edge = self.geo.add_edge(a, b)
                    self.geo.select(Hit(HitKind.EDGE, edge))
            elif self.tool == ARROW and not self.moved:
                if self.target.kind == HitKind.NONE:
                    self.geo.clear_selection()
                else:
                    self.geo.select(self.target, True)
            return True
        return False
