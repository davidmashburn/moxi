"""Run Ripple Tank on Metal with the desktop or touch presentation."""
from std.sys import argv
from moxi import WindowConfig
from moxi.desktop import run_accelerated_window
from moxi.scene_canvas_view import SceneCanvasView
from moxi_demo.ripple_app import DesktopRippleApp, TouchRippleApp

comptime MetalWindowDemo = SceneCanvasView[DesktopRippleApp]


def main() raises:
    var args = argv()
    var config = WindowConfig("Moxi Metal ripple tank", 640, 420)
    if len(args) == 1:
        var desktop = MetalWindowDemo()
        run_accelerated_window(desktop, config)
    elif len(args) == 2 and args[1] == "--touch":
        var touch = SceneCanvasView[TouchRippleApp]()
        run_accelerated_window(touch, config)
    else:
        raise Error("Usage: moxi-metal-window-demo [--touch]")
