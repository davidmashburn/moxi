"""Method picker shared by Grayscale edits and live layer effects."""
from moxi import app_host as h
from moxi.pixel_color import GrayMode


comptime OPEN = 1541
comptime BACK = OPEN+1
comptime METHOD = BACK+1
comptime END = METHOD+GrayMode.COUNT


def name(mode: GrayMode) -> String:
    return ("Luma" if mode == GrayMode.LUMA else "Luminance" if mode == GrayMode.LUMINANCE
            else "Lightness" if mode == GrayMode.LIGHTNESS else "Average" if mode == GrayMode.AVERAGE
            else "Value")


def height(rail: Float32) -> Float32:
    return 50 if rail >= 490 else 100


def controls(mode: GrayMode, idle: Bool, left: Float32, top: Float32, rail: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var columns = GrayMode.COUNT if rail >= 490 else 3
    for i in range(GrayMode.COUNT):
        var row = i//columns
        var step = (rail+4)/Float32(min(columns,GrayMode.COUNT-row*columns))
        var active = mode == GrayMode(i)
        var action = Int32(METHOD+i)
        h.button(action,left+Float32(i%columns)*step,top+50*Float32(row),step-4,44,
                 name(GrayMode(i)),"",h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
        h.control_state(action,idle,active)
