"""Interactive line-fractal catalog lesson for portable scene hosts."""

from moxi import app_host
from moxi.event import Event
from moxi.geometry import Rect
from moxi.hosted_component import FrameAnimatable, HostedSceneState
from moxi.column_view import ColumnView
from moxi.scene import Scene
from moxi_fractal import FractalState


struct FractalHostedDemo(HostedSceneState, FrameAnimatable):
    """Shared fractal explorer presented through the scene bitmap path."""

    var fractal: FractalState

    def __init__(out self) raises:
        self.fractal = FractalState()

    def build(self, bounds: Rect) -> ColumnView:
        return self.fractal.build(bounds)

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        return self.fractal.update(event, view)

    def clipboard_copy(mut self, target: Int, view: ColumnView) -> String:
        return self.fractal.clipboard_copy(target, view)

    def clipboard_cut(mut self, target: Int, view: ColumnView) -> String:
        return self.fractal.clipboard_cut(target, view)

    def clipboard_paste(mut self, target: Int, text: String, view: ColumnView) -> Bool:
        return self.fractal.clipboard_paste(target, text, view)

    def scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:
        _ = canvas_id
        app_host.set_canvas_captures_pan(True)
        return self.fractal.build_scene(bounds)

    def advance_frame(mut self, dt: Float32) -> Bool:
        var nanoseconds = Int(max(Float32(0.0), dt) * 1_000_000_000.0)
        return self.fractal.advance_frame(nanoseconds)