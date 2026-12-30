"""GPU scene component; links the offscreen Metal renderer."""

from moxi.desktop import AcceleratedRenderer
from moxi import App, ColumnView, Rect, Scene
from moxi.component import Component

from moxi_demo.metal_scene_lesson import (
    METAL_SCENE_CANVAS_ID,
    build_metal_scene_column,
    metal_scene_desktop_body,
    metal_scene_geometry,
)


struct MetalSceneDemo(Component):
    """A component owns the scene; the host chooses the Metal renderer."""

    def __init__(out self):
        pass

    def build(self, bounds: Rect) -> ColumnView:
        _ = METAL_SCENE_CANVAS_ID
        return build_metal_scene_column(bounds, metal_scene_desktop_body())

    def scene(self, bounds: Rect) -> Scene:
        return metal_scene_geometry(bounds)


def main() raises:
    var bounds = Rect(0.0, 0.0, 320.0, 220.0)
    var app = App[MetalSceneDemo](MetalSceneDemo(), bounds)
    var scene = app.component.scene(bounds)
    var renderer = AcceleratedRenderer(320, 220)
    if not renderer.is_ready():
        print("Moxi Metal unavailable")
        return
    renderer.render_scene(scene)
    print("Moxi Metal frames: ", renderer.frame_count())
    print("Moxi Metal vertices: ", renderer.vertex_count())
    print("Moxi Metal checksum: ", renderer.checksum())
    renderer.shutdown()