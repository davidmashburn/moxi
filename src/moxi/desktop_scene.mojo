"""Present an application and its custom canvas at one frame boundary."""

from .app_runtime import App
from .component import Component
from .desktop import DESKTOP_BACKEND, DesktopWindow, DesktopRenderer, DesktopCanvasSceneRenderer
from .backend import BACKEND_LINUX
from .paint import SURFACE_KIND
from .frame import FramePacket
from .scene import Scene
from .native_frame import NativeFrameRenderer
from .window_services import present_frame


def pump(mut window: DesktopWindow, timeout: Float32) raises:
    # GTK separates waiting from event pumping.
    comptime if DESKTOP_BACKEND == BACKEND_LINUX:
        window.wait_for_work(timeout)
    window.pump()


def present[C: Component & Deinitable](
    mut app: App[C], mut renderer: DesktopRenderer, mut canvas: DesktopCanvasSceneRenderer,
    layer: Int, var scene: Scene,
) raises:
    var commands = app.paint()
    var bounds = app.view.bounds_for(layer)
    comptime if DESKTOP_BACKEND == BACKEND_LINUX:
        # Linux uses the existing ordered frame presenter. Its legacy canvas
        # widget entrypoint deliberately rejects calls; FrameRenderer lowers
        # the canvas to a panel and inserts the scene at that layer.
        var packet = FramePacket()
        for index in range(commands.count()):
            var command = commands.command(index)
            if command.kind == SURFACE_KIND:
                # Legacy App paint carries the host clear color as a command;
                # it is not an ordered retained widget slot.
                renderer.draw_surface(command)
            else:
                packet.commands.append(command)
        packet.scene = scene^
        packet.scene_clip = bounds
        packet.custom_layer = layer
        var frame_renderer = NativeFrameRenderer[DESKTOP_BACKEND]()
        frame_renderer.render(packet)
    else:
        renderer.begin_frame()
        for index in range(commands.count()):
            renderer.draw(commands.command(index))
        canvas.set_clip(bounds)
        canvas.render_scene(scene)
    renderer.update_accessibility(app.accessibility())
    renderer.end_frame()
    # Flush the complete frame before waiting.
    present_frame()
    app.clear_invalidation()
