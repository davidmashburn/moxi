"""Drive any portable canvas view from the immediate app host."""
from .app_host import HostedApp
from .canvas import CanvasView
from .geometry import Rect
from .host_canvas import HostCanvas


struct HostedCanvasView[View: CanvasView](HostedApp):
    var view: Self.View

    def __init__(out self):
        self.view = Self.View()

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        var canvas = HostCanvas()
        return self.view.frame(canvas, Rect(0, top_inset, width, height - top_inset - bottom_inset), dt)

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        self.view.input(kind, id, x, y)
