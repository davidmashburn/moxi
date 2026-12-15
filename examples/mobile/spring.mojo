"""Spring study: one portable Mojo app for any moxi_app.h presenter."""
from std.ffi import external_call
from std.memory import Pointer
from std.sys import size_of, align_of
from std.math import sin, cos
from moxi.app_host import (
    STATE_BYTES, STATE_ALIGNMENT,
    ACTION, FONT_SERIF, WEIGHT_BOLD, STYLE_PRIMARY, STYLE_SECONDARY,
    begin, end, clip, pop_clip, rect, ellipse, line, text, button, slider,
)
from palette import PAPER, INK, BRASS, WHITE, SECONDARY_FILL, SLIDER_TRACK
from spring_model import (
    SpringModel, SpringLayout, SPRING_DAMPING, SPRING_PLUCK, SPRING_RESET,
)

comptime SPRING_TITLE = 110
comptime SPRING_HINT = 111
comptime SPRING_DAMPING_LABEL = 112


struct SpringApp(ImplicitlyCopyable):
    var model: SpringModel
    var layout: SpringLayout

    def __init__(out self):
        self.model = SpringModel()
        self.layout = SpringLayout()


def app_state() -> Pointer[SpringApp, MutUntrackedOrigin]:
    comptime assert size_of[SpringApp]() <= STATE_BYTES, "App exceeds host state storage"
    comptime assert align_of[SpringApp]() <= STATE_ALIGNMENT, "App requires greater state alignment"
    return external_call["moxi_host_app_state", Pointer[SpringApp, MutUntrackedOrigin]]()


def draw_spring(layout: SpringLayout, displacement: Float32):
    var w = layout.width
    var h = layout.stage_height
    var ox = layout.left
    var oy = layout.stage_top
    var x = ox + w * 0.5
    var rest = oy + h * 0.56
    var y = rest + displacement * h * 0.28
    rect(ox, oy, w, h, 18, INK)
    clip(ox, oy, w, h, 18)
    for i in range(16, Int(w) - 8, 16):
        for j in range(16, Int(h) - 8, 16):
            ellipse(ox + Float32(i), oy + Float32(j), 1.4, 1.4, 0xFFFFFF29)
    for i in range(20, Int(w) - 20, 8):
        line(ox + Float32(i), rest, ox + min(Float32(i) + 3, w - 20), rest,
             1, 0xFFFFFF52)
    var start = oy + 27
    var stop = y - 29
    var previous_x = x
    var previous_y = oy + 18
    for i in range(161):
        var t = Float32(i) / 160
        var angle = Float32(16 * 3.141592653589793) * t
        var next_x = x + 15 * sin(angle)
        var next_y = start + (stop - start) * t + 4 * (1 - cos(angle))
        line(previous_x, previous_y, next_x, next_y, 2.8, BRASS)
        previous_x = next_x
        previous_y = next_y
    line(previous_x, previous_y, x, y, 2.8, BRASS)
    rect(x - 21, oy + 15, 42, 5, 2.5, BRASS)
    ellipse(x - 29, y - 24, 58, 58, 0x00000026)
    ellipse(x - 29, y - 29, 58, 58, BRASS)
    for i in range(-1, 2):
        line(x - 9, y + 4 * Float32(i), x + 9, y + 4 * Float32(i), 1, INK)
    pop_clip()


@export
def moxi_app_reset() abi("C"):
    app_state()[] = SpringApp()


@export
def moxi_app_frame(width: Float32, height: Float32, top_inset: Float32,
                   bottom_inset: Float32, dt: Float32) abi("C") -> Int32:
    var state = app_state()
    state[].layout = SpringLayout(width, height, top_inset, bottom_inset)
    state[].model.advance(dt)
    var layout = state[].layout
    begin(PAPER)
    text(SPRING_TITLE, layout.left, layout.top, layout.width, 50,
         "Spring study", 44, face=FONT_SERIF, color=INK)
    text(SPRING_HINT, layout.left, layout.top + 54, layout.width, 21,
         "Pull the brass weight and let go.", 17, color=INK)
    draw_spring(layout, state[].model.displacement)
    text(SPRING_DAMPING_LABEL, layout.left, layout.damping_top,
         layout.width, 20, "Damping", 17, weight=WEIGHT_BOLD, color=INK)
    slider(SPRING_DAMPING, layout.left, layout.slider_top, layout.width, 32,
           "Damping", state[].model.damping, INK, SLIDER_TRACK)
    var button_width = (layout.width - 10) * 0.5
    button(SPRING_PLUCK, layout.left, layout.actions_top, button_width, 48,
           "Pluck spring", "∿", STYLE_PRIMARY, INK, WHITE, 16)
    button(SPRING_RESET, layout.left + button_width + 10, layout.actions_top,
           button_width, 48, "Reset", "↺", STYLE_SECONDARY,
           SECONDARY_FILL, INK, 16)
    end()
    return Int32(not state[].model.dragging and (state[].model.displacement != 0 or state[].model.velocity != 0))


@export
def moxi_app_input(kind: Int32, id: Int32, x: Float32, y: Float32) abi("C"):
    var state = app_state()
    if kind == ACTION:
        state[].model.action(id, x)
        return
    var layout = state[].layout
    state[].model.input(kind, id, x - layout.left, y - layout.stage_top,
                        layout.width, layout.stage_height)
