"""Metal scene catalog lesson through the portable Metal canvas presenter."""

from moxi import Color, ColumnView, Rect, Scene
from moxi.event import Event
from moxi.host_metal_scene import HostedMetalCanvasPresenter
from moxi.hosted_component import HostedMetalSceneState

from .metal_scene_lesson import (
    METAL_SCENE_CANVAS_ID,
    build_metal_scene_column,
    metal_scene_geometry,
    metal_scene_portable_body,
)


comptime METAL_METRICS_LABEL_ID = 12


struct MetalSceneHostedDemo(HostedMetalSceneState):
    """GPU lesson scene rendered through Metal when the host links the bridge."""

    var metrics_note: String

    def __init__(out self) raises:
        self.metrics_note = String("Metal: probing…")

    def hosted_label_text(mut self, node_id: Int, layout_text: String) -> String:
        if node_id == METAL_METRICS_LABEL_ID:
            return self.metrics_note
        return layout_text

    def metal_canvas_id(self) -> Int:
        return METAL_SCENE_CANVAS_ID

    def build(self, bounds: Rect) -> ColumnView:
        var wrap_width = bounds.width - 40.0
        if wrap_width < 0.0:
            wrap_width = 0.0
        var root = build_metal_scene_column(
            bounds, metal_scene_portable_body(), 36.0
        )
        root.add_label(METAL_METRICS_LABEL_ID, self.metrics_note, 0.0)
        root.set_preferred_width(METAL_METRICS_LABEL_ID, wrap_width)
        root.set_wrap(METAL_METRICS_LABEL_ID)
        root.set_intrinsic_height(METAL_METRICS_LABEL_ID)
        root.layout()
        return root^

    def scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:
        _ = canvas_id
        return metal_scene_geometry(bounds)

    def present_metal_canvas(
        mut self,
        scene: Scene,
        bounds: Rect,
        fill: Color,
        mut presenter: HostedMetalCanvasPresenter,
    ) raises:
        presenter.present(scene, bounds, fill)
        var ready, frames, vertices, checksum = presenter.metrics()
        if ready != 0:
            self.metrics_note = (
                "Metal ready · frames "
                + String(frames)
                + " · vertices "
                + String(vertices)
                + " · checksum "
                + String(checksum)
            )
        else:
            self.metrics_note = "Metal unavailable (vector fallback)"

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        _ = event
        _ = view
        return False