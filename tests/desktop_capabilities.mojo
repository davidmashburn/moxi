"""Link without any native objects on GTK or with -D MOXI_PORTABLE_HOST=1."""

from moxi import Point, Rect, Scene, WindowConfig, default_label_style, test_check
from moxi.host_capabilities import HAS_CORETEXT
from moxi.host_text import inspect_system_text
from moxi.desktop import (
    HAS_WINDOW_INSTANCES, HAS_MENU_COMMANDS, HAS_DESKTOP_DEVELOPMENT,
    HAS_ACCELERATED_WINDOW, DesktopWindowInstance, DesktopDemoRunner,
    DesktopLiveEditor, DesktopLiveScript, AcceleratedWindow, AcceleratedRenderer,
    AcceleratedCanvasPainter, add_menu_command, enable_menu_command,
    reset_input, run_accelerated_window,
)
from moxi.metal import MetalSceneApp


struct EmptyScene(MetalSceneApp):
    def __init__(out self):
        pass

    def frame(mut self, bounds: Rect, pointer: Point, down: Bool, dt: Float32) -> Scene:
        return Scene()


def main() raises:
    # The supported branches type-check on every host. An unavailable adapter
    # must not contribute a native reference, including from its destructor.
    comptime if not HAS_CORETEXT:
        var result = inspect_system_text("Fallback", default_label_style(), 0.0, 1)
        test_check(not result[1] and result[0].measurement.size.width > 0.0)
    comptime if HAS_WINDOW_INSTANCES:
        var window = DesktopWindowInstance()
        test_check(not window.is_created())
    else:
        try:
            reset_input()
            test_check(False)
        except:
            pass
    comptime if HAS_MENU_COMMANDS:
        enable_menu_command(0, False)
    else:
        try:
            add_menu_command("Menu", "Item", 0)
            test_check(False)
        except:
            pass
    comptime if HAS_DESKTOP_DEVELOPMENT:
        var editor = DesktopLiveEditor()
        var script = DesktopLiveScript()
        var runner = DesktopDemoRunner()
        test_check(editor.handle != 0 and not script.loaded and not runner.is_running())
    comptime if HAS_ACCELERATED_WINDOW:
        var accelerated = AcceleratedWindow()
        test_check(not accelerated.is_open())
        var renderer = AcceleratedRenderer()
        renderer.shutdown()
        var painter = AcceleratedCanvasPainter()
        painter.shutdown()
    else:
        var app = EmptyScene()
        try:
            run_accelerated_window(app, WindowConfig("Test", 80, 80))
            test_check(False)
        except:
            pass
    print("Desktop capability checks passed")
