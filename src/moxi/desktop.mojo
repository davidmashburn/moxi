"""Desktop application services. Only the host chooses the window transport."""

from std.ffi import external_call
from .desktop_capabilities import (
    HAS_APPKIT, HAS_WINDOW_INSTANCES, HAS_MENU_COMMANDS,
    HAS_DESKTOP_DEVELOPMENT, HAS_ACCELERATED_WINDOW,
)
from .window import WindowConfig
from .host_capabilities import DESKTOP_BACKEND
from .backend import BACKEND_MACOS_APPKIT
from .native_window import NativeRenderer, NativeWindow, NativeCanvasPainter, NativeCanvasSceneRenderer
from .native_frame import NativeFrameRenderer
from .native_clipboard import NativeClipboard
from .resources import ImageResource
from .native_instance import MacOSWindowInstance
from .macos import (
    MacOSLiveEditor, MacOSLiveScript, LiveBuildStatus, MacOSDemoRunner,
    add_menu_command as _add_menu_command, enable_menu_command as _enable_menu_command,
)
from .metal import (
    MacOSMetalCanvasPainter, MacOSMetalRenderer, MacOSMetalWindow,
    MetalSceneApp, run_metal_window,
)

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


def run_accelerated_window[App: MetalSceneApp](mut component: App, config: WindowConfig) raises:
    comptime if HAS_ACCELERATED_WINDOW:
        run_metal_window(component, config)
    else:
        raise Error("Accelerated windows are unavailable on the selected host")


def add_menu_command(group: String, label: String, target: Int) raises:
    comptime if HAS_MENU_COMMANDS:
        _add_menu_command(group, label, target)
    else:
        raise Error("Menu commands are unavailable on the selected host")


def enable_menu_command(target: Int, enabled: Bool):
    comptime assert HAS_MENU_COMMANDS, "Menu commands are unavailable on the selected host"
    _enable_menu_command(target, enabled)


def reset_input() raises:
    comptime if HAS_APPKIT:
        external_call["moxi_window_reset_input", NoneType]()
    else:
        raise Error("Native input reset is currently supported on macOS only")


def set_paint_cache(enabled: Bool):
    external_call["moxi_window_set_custom_paint_cache_enabled", NoneType](Int32(enabled))


def reduced_motion() -> Bool:
    return external_call["moxi_system_reduced_motion", Int32]() != 0


def register_application_icon(
    mut renderer: DesktopRenderer, id: Int, description: String, width: Int, height: Int,
) raises:
    """Resolve a host application icon when available, otherwise keep the placeholder."""
    comptime if HAS_APPKIT:
        renderer.register_image(ImageResource(id, "NSApplicationIcon", description, width, height))
