"""Regression checks for hosted catalog frame presentation call counts."""

from moxi import Color, ColumnView, Rect, default_panel_style, default_surface_style, test_check
from moxi.event import Event
from moxi.hosted_component import HostedSceneState, present_scene_component
from moxi.scene import Scene


comptime FRAME_TEST_CANVAS_ID = 42


struct FrameCountingSceneDemo(HostedSceneState):
    """Hosted lesson stub with explicit scene accounting per frame."""

    var scene_calls: Int
    var last_scene_bounds: Rect

    def __init__(out self) raises:
        self.scene_calls = 0
        self.last_scene_bounds = Rect(0.0, 0.0, 0.0, 0.0)

    def build(self, bounds: Rect) -> ColumnView:
        var root = ColumnView(bounds, 20.0, 10.0)
        root.set_surface_style(default_surface_style())
        root.set_panel(
            0,
            Rect(bounds.x + 8.0, bounds.y + 8.0, bounds.width - 16.0, bounds.height - 16.0),
            default_panel_style(),
        )
        root.add_label(1, "Frame counting scene host", 20.0)
        root.add_canvas(FRAME_TEST_CANVAS_ID, "canvas", bounds.height - 72.0)
        root.layout()
        return root^

    def scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:
        self.scene_calls += 1
        self.last_scene_bounds = bounds
        _ = canvas_id
        var scene = Scene()
        scene.append_text(
            1,
            "counted",
            Rect(bounds.x + 4.0, bounds.y + 4.0, bounds.width - 8.0, 24.0),
            Color(0.1, 0.1, 0.1, 1.0),
        )
        return scene^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        _ = event
        _ = view
        return False


def main() raises:
    var demo = FrameCountingSceneDemo()
    var bounds = Rect(0.0, 0.0, 400.0, 600.0)
    present_scene_component(demo, bounds)
    test_check(demo.scene_calls == 1)
    test_check(demo.last_scene_bounds.width > 0.0)
    test_check(demo.last_scene_bounds.height > 0.0)
    present_scene_component(demo, bounds)
    test_check(demo.scene_calls == 2)
    print("PASS hosted catalog frame scenes=", demo.scene_calls)