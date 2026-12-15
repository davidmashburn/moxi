"""Counter screen: portable app-owned state, layout and control declarations."""
from std.ffi import external_call
from std.memory import Pointer
from std.sys import size_of, align_of
from moxi.app_host import (
    STATE_BYTES, STATE_ALIGNMENT,
    ACTION, FONT_SERIF, WEIGHT_BOLD, ALIGN_CENTER, STYLE_PRIMARY, STYLE_SECONDARY,
    begin, end, rect, text, button,
)
from palette import PAPER, INK, BRASS, WHITE, SECONDARY_FILL
from counter_model import CounterModel, COUNTER_INCREMENT, COUNTER_RESET

comptime COUNTER_TITLE = 210
comptime COUNTER_HINT = 211
comptime COUNTER_LABEL = 212
comptime COUNTER_VALUE = 213


def app_state() -> Pointer[CounterModel, MutUntrackedOrigin]:
    comptime assert size_of[CounterModel]() <= STATE_BYTES, "App exceeds host state storage"
    comptime assert align_of[CounterModel]() <= STATE_ALIGNMENT, "App requires greater state alignment"
    return external_call["moxi_host_app_state", Pointer[CounterModel, MutUntrackedOrigin]]()


@export
def moxi_app_reset() abi("C"):
    app_state()[] = CounterModel()


@export
def moxi_app_frame(width: Float32, height: Float32, top_inset: Float32,
                   bottom_inset: Float32, dt: Float32) abi("C") -> Int32:
    _ = dt
    var top = max(top_inset, 0) + 12
    var content_width = max(width - 40, 1)
    var card_top = top + 102
    var card_height = max(Float32(164), min(Float32(300), height - top - max(bottom_inset, 0) - 202))
    begin(PAPER)
    text(COUNTER_TITLE, 20, top, content_width, 54, "Counter", 44,
         face=FONT_SERIF, color=INK)
    text(COUNTER_HINT, 20, top + 58, content_width, 24,
         "A small stateful Mojo application.", 17, color=INK)
    rect(20, card_top, content_width, card_height, 18, INK)
    text(COUNTER_LABEL, 36, card_top + 26, max(content_width - 32, 1), 24,
         "Running total", 17, align=ALIGN_CENTER, color=PAPER)
    # Fixed stack storage keeps the app object independent of Mojo's allocating
    # String formatter, whose compiler runtime is unavailable on iOS devices.
    var buffer = SIMD[DType.uint8, 32](0)
    buffer[0] = 67
    buffer[1] = 111
    buffer[2] = 117
    buffer[3] = 110
    buffer[4] = 116
    buffer[5] = 58
    buffer[6] = 32
    var value = Int64(app_state()[].counter.count)
    var divisor = Int64(1)
    while value // divisor >= 10:
        divisor *= 10
    var offset = 7
    while divisor > 0:
        buffer[offset] = UInt8(value // divisor + 48)
        value %= divisor
        divisor //= 10
        offset += 1
    external_call["moxi_host_text", NoneType](
        Int32(COUNTER_VALUE), Float32(36), card_top + 60,
        max(content_width - 32, 1), Float32(84),
        Pointer(to=buffer).unsafe_bitcast[UInt8](), Float32(42),
        Int32(FONT_SERIF), Int32(0), Int32(ALIGN_CENTER), UInt32(BRASS))
    var button_top = card_top + card_height + 16
    var button_width = (content_width - 10) * 0.5
    button(COUNTER_INCREMENT, 20, button_top, button_width, 48, "Increment",
           "+", STYLE_PRIMARY, INK, WHITE, 16)
    button(COUNTER_RESET, 30 + button_width, button_top, button_width, 48,
           "Reset", "↺", STYLE_SECONDARY, SECONDARY_FILL, INK, 16)
    end()
    return 0


@export
def moxi_app_input(kind: Int32, id: Int32, x: Float32, y: Float32) abi("C"):
    _ = x
    _ = y
    if kind == ACTION:
        app_state()[].action(id)
