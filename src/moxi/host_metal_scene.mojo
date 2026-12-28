"""Present portable scene canvases through the shared Metal offscreen renderer."""

from std.collections import List
from std.ffi import external_call
from std.memory import Pointer
from std.math import ceil

from . import app_host
from .host_capabilities import CANVAS_ONLY
from .geometry import Rect
from .metal import MacOSMetalRenderer
from .scene import Scene
from .host_scene_canvas import present_scene_in_rect
from .style import Color


struct HostedMetalCanvasPresenter:
    """Reuses one Metal renderer; readbacks RGBA once per canvas layout size."""

    var renderer: Optional[MacOSMetalRenderer]
    var live: Bool
    var cache_width: Int
    var cache_height: Int
    var cache_rgba: List[UInt8]
    var last_checksum: Int
    var last_frame_count: Int
    var last_vertex_count: Int

    def __init__(out self):
        self.renderer = None
        self.live = False
        self.cache_width = 0
        self.cache_height = 0
        self.cache_rgba = List[UInt8]()
        self.last_checksum = 0
        self.last_frame_count = 0
        self.last_vertex_count = 0

    def _metal_runtime_available(self) -> Bool:
        return external_call["moxi_metal_available", Int32]() != 0

    def metrics(self) -> Tuple[Int, Int, Int, Int]:
        comptime if CANVAS_ONLY:
            return (0, 0, 0, 0)
        if not self.live or not self.renderer.value().is_ready():
            return (0, self.last_frame_count, self.last_vertex_count, self.last_checksum)
        return (
            1,
            self.last_frame_count,
            self.last_vertex_count,
            self.last_checksum,
        )

    def present(mut self, scene: Scene, bounds: Rect, background: Color) raises:
        comptime if CANVAS_ONLY:
            present_scene_in_rect(scene, bounds, background)
            return
        if bounds.width <= 1.0 or bounds.height <= 1.0 or scene.count() == 0:
            return
        var pixel_width = Int(ceil(Float64(bounds.width)))
        var pixel_height = Int(ceil(Float64(bounds.height)))
        if pixel_width < 1:
            pixel_width = 1
        if pixel_height < 1:
            pixel_height = 1
        if pixel_width > 2048:
            pixel_width = 2048
        if pixel_height > 2048:
            pixel_height = 2048

        if not self._metal_runtime_available():
            present_scene_in_rect(scene, bounds, background)
            return

        if not self.live:
            self.renderer = MacOSMetalRenderer(pixel_width, pixel_height)
            self.live = self.renderer.value().is_ready()

        if not self.live:
            present_scene_in_rect(scene, bounds, background)
            return

        if self.renderer.value().width != pixel_width or self.renderer.value().height != pixel_height:
            _ = self.renderer.value().resize(pixel_width, pixel_height)

        if self.cache_width != pixel_width or self.cache_height != pixel_height or len(self.cache_rgba) == 0:
            self.renderer.value().render_scene(scene)
            self.last_frame_count = self.renderer.value().frame_count()
            self.last_vertex_count = self.renderer.value().vertex_count()
            self.last_checksum = self.renderer.value().checksum()
            var needed = pixel_width * pixel_height * 4
            if len(self.cache_rgba) < needed:
                self.cache_rgba = List[UInt8]()
                for _ in range(needed):
                    self.cache_rgba.append(UInt8(0))
            var copied = external_call["moxi_metal_copy_rgba", Int32](
                self.cache_rgba.unsafe_ptr(),
                Int32(pixel_width),
                Int32(pixel_height),
            )
            if copied == 0:
                self.cache_rgba = List[UInt8]()
            else:
                self.cache_width = pixel_width
                self.cache_height = pixel_height

        if len(self.cache_rgba) == 0:
            present_scene_in_rect(scene, bounds, background)
            return

        external_call["moxi_host_bitmap", NoneType](
            self.cache_rgba.unsafe_ptr(),
            Int32(len(self.cache_rgba)),
            Int32(pixel_width),
            Int32(pixel_height),
            bounds.x,
            bounds.y,
            bounds.width,
            bounds.height,
            Float32(1.0),
        )

    def shutdown(mut self):
        comptime if CANVAS_ONLY:
            return
        if self.live:
            self.renderer.value().shutdown()
            self.live = False
        self.cache_rgba = List[UInt8]()
        self.cache_width = 0
        self.cache_height = 0