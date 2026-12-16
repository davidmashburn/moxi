"""Portable canvas commands presented through the scalar native app host."""

from . import app_host
from .canvas import Canvas
from .geometry import Point, Rect
from .palette import Color
from .view_leaf import Button


def _packed(color: Color) -> UInt32:
    return (
        (UInt32(app_host.clamp(color.red, 0, 1) * 255) << 24)
        | (UInt32(app_host.clamp(color.green, 0, 1) * 255) << 16)
        | (UInt32(app_host.clamp(color.blue, 0, 1) * 255) << 8)
        | UInt32(app_host.clamp(color.alpha, 0, 1) * 255)
    )


struct HostCanvas(Canvas):
    """Stateless adapter for the host selected by the current app callback."""

    def __init__(out self):
        pass

    def begin(mut self, bounds: Rect, color: Color):
        app_host.begin(_packed(color))

    def end(mut self):
        app_host.end()

    def label(
        mut self, id: Int, text: String, bounds: Rect, size: Float32,
        bold: Bool, color: Color,
    ):
        app_host.text(
            Int32(id), bounds.x, bounds.y, bounds.width, bounds.height, text, size,
            weight=Int32(app_host.WEIGHT_BOLD if bold else app_host.WEIGHT_REGULAR),
            color=_packed(color),
        )

    def button(mut self, control: Button, fill: Color, ink: Color, radius: Float32):
        var bounds = control.bounds
        app_host.button(
            Int32(control.id), bounds.x, bounds.y, bounds.width, bounds.height,
            control.text, "", app_host.STYLE_PRIMARY, _packed(fill), _packed(ink), radius,
        )

    def append_line(
        mut self, id: Int, start: Point, end: Point, color: Color, width: Float32,
    ):
        app_host.line(start.x, start.y, end.x, end.y, width, _packed(color))

    def fill_rect(mut self, bounds: Rect, color: Color):
        app_host.rect(bounds.x, bounds.y, bounds.width, bounds.height, 0, _packed(color))

    def vertical_gradient(mut self, bounds: Rect, top: Color, bottom: Color):
        app_host.vertical_gradient(
            bounds.x, bounds.y, bounds.width, bounds.height, _packed(top), _packed(bottom),
        )

    def push_clip(mut self, bounds: Rect):
        app_host.clip(bounds.x, bounds.y, bounds.width, bounds.height, 0)

    def pop_clip(mut self):
        app_host.pop_clip()

    def stroke_circle(
        mut self, center: Point, radius: Float32, width: Float32, color: Color,
    ):
        app_host.stroke_ellipse(
            center.x - radius, center.y - radius, radius * 2, radius * 2,
            width, _packed(color),
        )
