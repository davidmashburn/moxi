"""Portable drawing operations and the per-window view driven by them."""
from .geometry import Point, Rect
from .palette import Color
from .scene import LineSink
from .view_leaf import Button


trait Canvas(LineSink):
    def begin(mut self, bounds: Rect, color: Color):
        ...

    def end(mut self):
        ...

    def label(mut self, id: Int, text: String, bounds: Rect, size: Float32, bold: Bool, color: Color):
        ...

    def button(mut self, control: Button, fill: Color, ink: Color, radius: Float32):
        ...

    def fill_rect(mut self, bounds: Rect, color: Color):
        ...

    def vertical_gradient(mut self, bounds: Rect, top: Color, bottom: Color):
        ...

    def push_clip(mut self, bounds: Rect):
        ...

    def pop_clip(mut self):
        ...

    def stroke_circle(mut self, center: Point, radius: Float32, width: Float32, color: Color):
        ...


trait CanvasView(ImplicitlyCopyable & Deinitable):
    def __init__(out self):
        ...

    def draw[C: Canvas](self, mut canvas: C, bounds: Rect):
        ...

    def frame[C: Canvas](mut self, mut canvas: C, bounds: Rect, dt: Float32) -> Bool:
        ...

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        ...

    def prime_host_input(mut self, bounds: Rect):
        """Apply the latest hosted layout rect before viewport input."""
        pass
