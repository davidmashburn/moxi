"""Desktop application services. Only the host chooses the window transport."""

from std.ffi import external_call
from .host_capabilities import DESKTOP_BACKEND
from .backend import BACKEND_MACOS_APPKIT
from .native_window import NativeRenderer, NativeWindow, NativeCanvasPainter, NativeCanvasSceneRenderer
from .native_frame import NativeFrameRenderer
from .native_clipboard import NativeClipboard
from .resources import ImageResource
from .native_instance import MacOSWindowInstance
from .macos import (
    MacOSLiveEditor, MacOSLiveScript, LiveBuildStatus, MacOSDemoRunner,
    add_menu_command, enable_menu_command,
)
from .metal import MacOSMetalCanvasPainter, MacOSMetalRenderer, MacOSMetalWindow, run_metal_window

# The two linked native_window transports are GTK and AppKit. Instance
# sessions, draft compilation and GPU windows require an extended host.
comptime DESKTOP_INVERT_SCROLL = DESKTOP_BACKEND == BACKEND_MACOS_APPKIT
comptime DesktopWindow = NativeWindow[DESKTOP_BACKEND, DESKTOP_INVERT_SCROLL]
comptime DesktopFrameRenderer = NativeFrameRenderer[DESKTOP_BACKEND]
comptime DesktopRenderer = NativeRenderer[DESKTOP_BACKEND]
comptime DesktopCanvasSceneRenderer = NativeCanvasSceneRenderer[DESKTOP_BACKEND]
comptime DesktopCanvasPainter = NativeCanvasPainter[DESKTOP_BACKEND]
comptime DesktopClipboard = NativeClipboard
comptime DesktopWindowInstance = MacOSWindowInstance
comptime DesktopLiveEditor = MacOSLiveEditor
comptime DesktopLiveScript = MacOSLiveScript
comptime DesktopDemoRunner = MacOSDemoRunner
comptime AcceleratedCanvasPainter = MacOSMetalCanvasPainter
comptime AcceleratedRenderer = MacOSMetalRenderer
comptime AcceleratedWindow = MacOSMetalWindow
comptime run_accelerated_window = run_metal_window


def reset_input():
    external_call["moxi_window_reset_input", NoneType]()


def set_paint_cache(enabled: Bool):
    external_call["moxi_window_set_custom_paint_cache_enabled", NoneType](Int32(enabled))


def reduced_motion() -> Bool:
    return external_call["moxi_system_reduced_motion", Int32]() != 0


def register_application_icon(
    mut renderer: DesktopRenderer, id: Int, description: String, width: Int, height: Int,
) raises:
    """Resolve a host application icon when available, otherwise keep the placeholder."""
    comptime if DESKTOP_BACKEND == BACKEND_MACOS_APPKIT:
        renderer.register_image(ImageResource(id, "NSApplicationIcon", description, width, height))
