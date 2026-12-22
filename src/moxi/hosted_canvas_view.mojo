"""Drive any portable canvas view from the immediate app host."""
from . import app_host
from .app_host import HostedApp
from .canvas import CanvasView
from .event import (
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
)
from .geometry import Rect
from .host_canvas import HostCanvas


struct HostedCanvasView[View: CanvasView](HostedApp):
    var view: Self.View
    var host_bounds: Rect

    def __init__(out self):
        self.view = Self.View()
        self.host_bounds = Rect(0, 0, 0, 0)

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        var top = max(Float32(0.0), top_inset)
        self.host_bounds = Rect(
            0.0,
            top,
            max(Float32(1.0), width),
            max(Float32(1.0), height - top - max(Float32(0.0), bottom_inset)),
        )
        var canvas = HostCanvas()
        return self.view.frame(canvas, self.host_bounds, dt)

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        self.view.prime_host_input(self.host_bounds)
        if kind == app_host.TOUCH_BEGIN:
            self.view.input(POINTER_DOWN_KIND, id, x, y)
        elif kind == app_host.TOUCH_UPDATE:
            self.view.input(POINTER_MOVE_KIND, id, x, y)
        elif kind == app_host.TOUCH_END:
            self.view.input(POINTER_UP_KIND, id, x, y)
        elif kind == app_host.POINTER_CANCEL:
            self.view.input(POINTER_CANCEL_KIND, id, x, y)
        else:
            self.view.input(kind, id, x, y)