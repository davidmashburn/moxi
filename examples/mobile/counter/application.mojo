"""Counter screen: portable app-owned state, layout and control declarations."""
from moxi.app_host import (
    HostedApp,
    is_button_press, FONT_SERIF, WEIGHT_BOLD, ALIGN_CENTER, STYLE_PRIMARY, STYLE_SECONDARY,
    begin, end, set_content_extent, rect, text, integer_text, button,
)
from palette import PAPER, INK, BRASS, WHITE, SECONDARY_FILL
from counter_model import CounterModel, COUNTER_INCREMENT, COUNTER_RESET

comptime COUNTER_TITLE = 210
comptime COUNTER_HINT = 211
comptime COUNTER_LABEL = 212
comptime COUNTER_VALUE = 213


struct App(HostedApp):
    var model: CounterModel

    def __init__(out self):
        self.model = CounterModel()

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        _ = dt
        var top = max(top_inset, 0) + 12
        var content_width = max(width - 40, 1)
        var card_top = top + 102
        var card_height = max(Float32(164), min(Float32(300), height - top - max(bottom_inset, 0) - 202))
        # Preserve normal card spacing until the buttons would leave the safe area.
        var available = height - max(bottom_inset, 0) - card_top - 16 - 48 - 12
        var compact = available < card_height
        var label_top = card_top + 26
        var value_top = card_top + 60
        var value_height: Float32 = 84
        if compact:
            card_height = max(Float32(96), available)
            value_height = 52
            label_top = card_top + (card_height - 28 - value_height) * 0.5
            value_top = label_top + 28
        begin(PAPER)
        text(COUNTER_TITLE, 20, top, content_width, 54, "Counter", 44,
             face=FONT_SERIF, color=INK)
        text(COUNTER_HINT, 20, top + 58, content_width, 24,
             "A small stateful Mojo application.", 17, color=INK)
        rect(20, card_top, content_width, card_height, 18, INK)
        text(COUNTER_LABEL, 36, label_top, max(content_width - 32, 1), 24,
             "Running total", 17, align=ALIGN_CENTER, color=PAPER)
        integer_text["Count: "](
            COUNTER_VALUE, 36, value_top, max(content_width - 32, 1), value_height,
            Int64(self.model.counter.count), 42, face=FONT_SERIF, align=ALIGN_CENTER, color=BRASS,
        )
        var button_top = card_top + card_height + 16
        var button_width = (content_width - 10) * 0.5
        button(COUNTER_INCREMENT, 20, button_top, button_width, 48, "Increment",
               "+", STYLE_PRIMARY, INK, WHITE, 16)
        button(COUNTER_RESET, 30 + button_width, button_top, button_width, 48,
               "Reset", "↺", STYLE_SECONDARY, SECONDARY_FILL, INK, 16)
        set_content_extent(width, max(height, button_top + 48 + 12 + max(bottom_inset, 0)))
        end()
        return False

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        if is_button_press(kind, x):
            self.model.action(id)
