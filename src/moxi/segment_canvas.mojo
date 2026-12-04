"""Renderer-neutral dense line-canvas contract.

Hosts implement ``SegmentCanvasPainter`` for component-owned canvases that
stream line batches, fills, circles, and optional bitmap compositing without
going through the full scene IR. The interactive fractal demo is the primary
consumer today; native and Metal adapters implement the same trait.
"""

from std.collections import List

from .geometry import Point, Rect
from .raster import RasterImage
from .style import Color


struct CanvasLineSegment(ImplicitlyCopyable):
    """One line segment in canvas-local coordinates."""

    var start: Point
    var end: Point

    def __init__(out self, start: Point, end: Point):
        self.start = start
        self.end = end


trait SegmentCanvasPainter:
    """Small host-facing drawing contract for dense custom canvases."""

    def set_canvas_bounds(mut self, bounds: Rect) raises:
        """Inform a host painter where the canvas lives in window coordinates."""
        pass

    def begin(mut self, clip: Rect) raises:
        pass

    def end(mut self) raises:
        pass

    def fill_rect(
        mut self,
        bounds: Rect,
        fill: Color,
        border: Color,
        border_width: Float32,
    ) raises:
        pass

    def line(
        mut self,
        start: Point,
        end: Point,
        color: Color,
        width: Float32,
    ) raises:
        pass

    def line_batch(
        mut self,
        ref segments: List[CanvasLineSegment],
        offset: Point,
        color: Color,
        width: Float32,
    ) raises:
        """Draw a uniform batch, with a per-line fallback for simple hosts."""
        for index in range(len(segments)):
            var segment = segments[index]
            self.line(
                Point(segment.start.x + offset.x, segment.start.y + offset.y),
                Point(segment.end.x + offset.x, segment.end.y + offset.y),
                color,
                width,
            )

    def circle(
        mut self,
        center: Point,
        radius: Float32,
        fill: Color,
        stroke: Color,
        stroke_width: Float32,
    ) raises:
        pass

    def begin_line_geometry(mut self) raises:
        """Start timing or batching the dense terminal-line portion."""
        pass

    def end_line_geometry(mut self) raises:
        """Finish timing or batching the dense terminal-line portion."""
        pass

    def bitmap(mut self, raster: RasterImage, bounds: Rect) raises:
        """Composite a streamed curve's bounded RGBA accumulator."""
        pass
