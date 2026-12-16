"""Record the common drawing interface as renderer-neutral scene commands."""

from std.collections import List

from .canvas import Canvas
from .geometry import Point, Rect
from .scene import Scene
from .scene_path import ScenePath
from .scene_text import (
    TEXT_ALIGN_CENTER,
    TEXT_BASELINE_MIDDLE,
    SceneTextStyle,
)
from .style import Color
from .view_leaf import Button


struct SceneCanvas(Canvas):
    """A retained canvas with the current frame's controls for hit testing."""

    var scene: Scene
    var buttons: List[Button]
    var _next_shape_id: Int

    def __init__(out self):
        self.scene = Scene()
        self.buttons = List[Button]()
        self._next_shape_id = -1

    def _shape_id(mut self) -> Int:
        """Keep automatically generated IDs deterministic across frames."""
        var id = self._next_shape_id
        self._next_shape_id -= 1
        return id

    def begin(mut self, bounds: Rect, color: Color):
        self.scene.commands.clear()
        self.buttons.clear()
        self._next_shape_id = -1
        self.fill_rect(bounds, color)

    def end(mut self):
        pass

    def label(
        mut self,
        id: Int,
        text: String,
        bounds: Rect,
        size: Float32,
        bold: Bool,
        color: Color,
    ):
        self.scene.append_text_styled(
            id,
            text,
            bounds,
            color,
            SceneTextStyle("system-ui", size, 700 if bold else 400, baseline=TEXT_BASELINE_MIDDLE),
        )

    def button(
        mut self,
        control: Button,
        fill: Color,
        ink: Color,
        radius: Float32,
    ):
        self.buttons.append(control)
        self.scene.append_rounded_rect(
            control.id, control.bounds, fill, radius
        )
        self.scene.append_text_styled(
            self._shape_id(),
            control.text,
            control.bounds,
            ink,
            SceneTextStyle(
                "system-ui",
                17.0,
                align=TEXT_ALIGN_CENTER,
                baseline=TEXT_BASELINE_MIDDLE,
            ),
        )

    def append_line(
        mut self,
        id: Int,
        start: Point,
        end: Point,
        color: Color,
        width: Float32,
    ):
        self.scene.append_line(id, start, end, color, width)

    def fill_rect(mut self, bounds: Rect, color: Color):
        self.scene.append_rect(self._shape_id(), bounds, color)

    def vertical_gradient(mut self, bounds: Rect, top: Color, bottom: Color):
        self.scene.append_linear_gradient(
            self._shape_id(),
            bounds,
            Point(bounds.x, bounds.y),
            Point(bounds.x, bounds.y + bounds.height),
            top,
            bottom,
        )

    def push_clip(mut self, bounds: Rect):
        self.scene.push_clip(self._shape_id(), bounds)

    def pop_clip(mut self):
        self.scene.pop_clip(self._shape_id())

    def stroke_circle(
        mut self,
        center: Point,
        radius: Float32,
        width: Float32,
        color: Color,
    ):
        if radius <= 0.0 or width <= 0.0:
            return
        # Four cubic arcs approximate a circle to within 0.03% of its radius.
        # One stroked path also avoids overlapping short line end caps.
        comptime CIRCLE_CONTROL_FACTOR: Float32 = 0.5522847498
        var control = radius * CIRCLE_CONTROL_FACTOR
        var x = center.x
        var y = center.y
        var path = ScenePath()
        path.move_to(Point(x + radius, y))
        path.cubic_to(
            Point(x + radius, y + control),
            Point(x + control, y + radius),
            Point(x, y + radius),
        )
        path.cubic_to(
            Point(x - control, y + radius),
            Point(x - radius, y + control),
            Point(x - radius, y),
        )
        path.cubic_to(
            Point(x - radius, y - control),
            Point(x - control, y - radius),
            Point(x, y - radius),
        )
        path.cubic_to(
            Point(x + control, y - radius),
            Point(x + radius, y - control),
            Point(x + radius, y),
        )
        path.close()
        self.scene.append_typed_path(
            self._shape_id(), path, Color(0.0, 0.0, 0.0, 0.0), color, width
        )
