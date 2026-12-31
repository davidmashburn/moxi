"""Native macOS specializations and AppKit development services."""

from std.ffi import external_call
from std.tempfile import TemporaryDirectory
from .local_files import write_text_checked
from .desktop_capabilities import HAS_DESKTOP_DEVELOPMENT
from .backend import BACKEND_MACOS_APPKIT
from .native_clipboard import NativeClipboard
from .geometry import Rect
from .native_window import (
    NativeCanvasPainter,
    NativeCanvasSceneRenderer,
    NativeRenderer,
    NativeWindow,
)


comptime MacOSRenderer = NativeRenderer[BACKEND_MACOS_APPKIT]
comptime MacOSCanvasSceneRenderer = NativeCanvasSceneRenderer[BACKEND_MACOS_APPKIT]
comptime MacOSCanvasPainter = NativeCanvasPainter[BACKEND_MACOS_APPKIT]
comptime MacOSWindow = NativeWindow[BACKEND_MACOS_APPKIT, True]


def add_menu_command(var group: String, var label: String, target: Int) raises:
    """Register a disabled press action on the selected window until close."""
    if not external_call["moxi_window_add_command", Int32](
        group.as_c_string_span().ptr(), label.as_c_string_span().ptr(), Int32(target)
    ):
        raise Error("Menu commands require an open window and unique nonnegative targets")


def enable_menu_command(target: Int, enabled: Bool):
    """Update the selected window's command, including while it is inactive."""
    external_call["moxi_window_enable_command", NoneType](Int32(target), Int32(enabled))


struct MacOSFileWatcher:
    """Small mtime watcher for source-driven development hosts."""

    var path: String
    var last_mtime: Int64

    def __init__(out self):
        comptime assert HAS_DESKTOP_DEVELOPMENT, "Selected host does not provide HAS_DESKTOP_DEVELOPMENT"
        self.path = ""
        self.last_mtime = -1

    def watch(mut self, path: String) -> Bool:
        self.path = path
        var source = self.path
        var c_source = source.as_c_string_span()
        self.last_mtime = external_call[
            "moxi_dev_source_mtime_ns",
            Int64,
        ](c_source.ptr())
        return self.last_mtime >= 0

    def changed(mut self) -> Bool:
        if self.path.count_codepoints() == 0:
            return False
        var source = self.path
        var c_source = source.as_c_string_span()
        var current = external_call[
            "moxi_dev_source_mtime_ns",
            Int64,
        ](c_source.ptr())
        if current < 0 or current == self.last_mtime:
            return False
        self.last_mtime = current
        return True

    def clear(mut self):
        self.path = ""
        self.last_mtime = -1


def _live_module_source(source: String) -> String:
    """Adapt a scene function for the loader, preserving explicit ABI modules."""
    var text = source
    # Ignore commented signatures when selecting a top-level entry point.
    var scene = source.startswith("def live_scene(") or "\ndef live_scene(" in source
    var frame = source.startswith("def moxi_live_frame(") or "\ndef moxi_live_frame(" in source
    if scene and not frame:
        text += '''
from moxi.desktop import DesktopCanvasSceneRenderer

@export
def moxi_live_frame(
    x: Float32,
    y: Float32,
    width: Float32,
    height: Float32,
) abi("C") -> Int32:
    """Render one edited component scene into the host-owned canvas."""
    var bounds = Rect(x, y, width, height)
    var scene = live_scene(bounds)
    var renderer = DesktopCanvasSceneRenderer()
    renderer.set_clip(bounds)
    try:
        renderer.render_scene(scene)
    except:
        return -1
    return Int32(scene.count())
'''
    return text^


struct MacOSLiveScript:
    """Build, load, and invoke Moxi's small development C ABI."""

    var loaded: Bool
    var build_revision: Int

    def __init__(out self):
        comptime assert HAS_DESKTOP_DEVELOPMENT, "Selected host does not provide HAS_DESKTOP_DEVELOPMENT"
        self.loaded = False
        self.build_revision = 0

    def reload(mut self, source: String, mtime: Int64) -> Bool:
        """Compile a source module and atomically swap its exported frame."""
        self.build_revision += 1
        try:
            with TemporaryDirectory() as root:
                var module = source
                with open(source, "r") as file:
                    var text = file.read()
                    var wrapped = _live_module_source(text)
                    if wrapped != text:
                        module = root + "/live.mojo"
                        write_text_checked(module, wrapped)
                var output = String(root, "/frame-", self.build_revision, "-", mtime, ".dylib")
                var c_source = module.as_c_string_span()
                var c_output = output.as_c_string_span()
                if not external_call["moxi_dev_build_live_script", Int32](
                    c_source.ptr(), c_output.ptr()
                ):
                    return False
                # dlopen retains the image after the scratch directory closes.
                if not external_call["moxi_dev_load_live_script", Int32](c_output.ptr()):
                    return False
                self.loaded = True
                return True
        except:
            pass
        return False

    def render(mut self, bounds: Rect) -> Bool:
        """Render the currently loaded module into its component canvas."""
        if not self.loaded:
            return False
        return external_call["moxi_dev_render_live_script", Int32](
            bounds.x,
            bounds.y,
            bounds.width,
            bounds.height,
        ) > 0

    def clear(mut self):
        external_call["moxi_dev_clear_live_script", NoneType]()
        self.loaded = False


comptime MacOSClipboard = NativeClipboard


struct LiveBuildStatus(ImplicitlyCopyable):
    """Native asynchronous build results, converted at the FFI boundary."""
    var value: Int32
    comptime IDLE = Self(0)
    comptime BUILDING = Self(1)
    comptime SUCCEEDED = Self(2)
    comptime FAILED = Self(3)

    def __init__(out self, value: Int32):
        self.value = value


struct MacOSLiveEditor:
    """Own an isolated scratch compiler; poll/load only on the UI thread."""
    var handle: UInt64

    def __init__(out self):
        comptime assert HAS_DESKTOP_DEVELOPMENT, "Selected host does not provide HAS_DESKTOP_DEVELOPMENT"
        self.handle = external_call["moxi_dev_editor_create", UInt64]()

    def __deinit__(deinit self):
        external_call["moxi_dev_editor_destroy", NoneType](self.handle)

    def start(mut self, source: String) -> Bool:
        var text = _live_module_source(source)
        if "\x00" in text:
            return False
        var utf8 = text.as_c_string_span()
        return external_call["moxi_dev_editor_start", Int32](self.handle, utf8.ptr()) != 0

    def poll(mut self) -> LiveBuildStatus:
        return LiveBuildStatus(external_call["moxi_dev_editor_poll", Int32](self.handle))

    def diagnostics(self) -> String:
        var count = Int(external_call["moxi_dev_editor_diagnostics_count", Int32](self.handle))
        var text = String("")
        var index = 0
        while index < count:
            var unit = Int(external_call["moxi_dev_editor_diagnostics_utf16_at", Int32](self.handle, Int32(index)))
            index += 1
            if unit >= 0xD800 and unit <= 0xDBFF and index < count:
                var low = Int(external_call["moxi_dev_editor_diagnostics_utf16_at", Int32](self.handle, Int32(index)))
                if low >= 0xDC00 and low <= 0xDFFF:
                    unit = 0x10000 + ((unit - 0xD800) << 10) + low - 0xDC00
                    index += 1
            if unit >= 0:
                text += chr(unit)
        return text


struct MacOSDemoRunner:
    """Launch one validated Pixi task as a sibling demo process."""

    def __init__(out self):
        comptime assert HAS_DESKTOP_DEVELOPMENT, "Selected host does not provide HAS_DESKTOP_DEVELOPMENT"
        pass

    def launch(mut self, task: String) raises -> Bool:
        """Launch a task name, rejecting shell syntax at the native boundary."""
        var task_copy = task
        var c_task = task_copy.as_c_string_span()
        return external_call["moxi_demo_launch", Int32](c_task.ptr()) != 0

    def is_running(self) raises -> Bool:
        """Return whether the most recently launched task is still running."""
        return external_call["moxi_demo_is_running", Int32]() != 0

    def exit_status(self) raises -> Int:
        """Return the last task's exit status, or -1 before it has exited."""
        return Int(external_call["moxi_demo_exit_status", Int32]())
