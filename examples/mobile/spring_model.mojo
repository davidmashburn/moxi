"""Portable spring state; independent of rendering and native controls."""
from moxi.accessibility import ACTION_INCREMENT, ACTION_DECREMENT
from moxi.app_host import (
    ACTION, SEMANTIC_ACTION, is_button_press,
    POINTER_DOWN, POINTER_UP, POINTER_MOVE, TOUCH_BEGIN, TOUCH_UPDATE,
    TOUCH_END, POINTER_CANCEL, clamp,
)

comptime SPRING_DAMPING = 101
comptime SPRING_PLUCK = 102
comptime SPRING_RESET = 103


struct SpringModel(ImplicitlyCopyable):
    var displacement: Float32
    var velocity: Float32
    var damping: Float32
    var dragging: Bool
    var pointer: Int32
    var grab_offset: Float32

    def __init__(out self):
        self.displacement = 0
        self.velocity = 0
        self.damping = 0.28
        self.dragging = False
        self.pointer = -1
        self.grab_offset = 0

    def reset(mut self):
        self = Self()

    def pluck(mut self):
        self.dragging = False
        self.pointer = -1
        self.displacement = 0.95
        self.velocity = 0

    def control(mut self, kind: Int32, id: Int32, value: Float32):
        # Direct slider changes are absolute. Semantic increments are relative.
        if id == SPRING_DAMPING:
            if kind == ACTION:
                self.action(id, value)
            elif kind == SEMANTIC_ACTION:
                if value == ACTION_INCREMENT:
                    self.action(id, self.damping + 0.1)
                elif value == ACTION_DECREMENT:
                    self.action(id, self.damping - 0.1)
        elif is_button_press(kind, value):
            self.action(id, value)

    def action(mut self, id: Int32, value: Float32):
        if id == SPRING_DAMPING:
            self.damping = clamp(value, 0, 1)
        elif id == SPRING_PLUCK:
            self.pluck()
        elif id == SPRING_RESET:
            self.reset()

    def advance(mut self, elapsed: Float32):
        if self.dragging or (self.displacement == 0 and self.velocity == 0):
            return
        var dt = clamp(elapsed, 0, 1.0 / 30)
        var drag = 1.2 + 11 * self.damping
        self.velocity += (-48 * self.displacement - drag * self.velocity) * dt
        self.displacement += self.velocity * dt
        if abs(self.velocity) + abs(self.displacement) < 0.004:
            self.velocity = 0
            self.displacement = 0

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32,
              width: Float32, height: Float32):
        var rest = height * 0.56
        var travel = height * 0.28
        var center = rest + self.displacement * travel
        var dx = x - width * 0.5
        var dy = y - center
        if (kind == TOUCH_BEGIN or kind == POINTER_DOWN) and not self.dragging:
            if travel <= 0 or dx * dx + dy * dy > 44 * 44:
                return
            self.dragging = True
            self.pointer = id
            self.grab_offset = dy
            self.velocity = 0
        if not self.dragging or self.pointer != id:
            return
        if kind != POINTER_CANCEL and travel > 0:
            self.displacement = clamp((y - rest - self.grab_offset) / travel, -1, 1)
        if kind == TOUCH_END or kind == POINTER_UP or kind == POINTER_CANCEL:
            self.dragging = False
            self.pointer = -1


struct SpringLayout(ImplicitlyCopyable):
    var left: Float32
    var top: Float32
    var width: Float32
    var stage_top: Float32
    var stage_height: Float32
    var damping_top: Float32
    var slider_top: Float32
    var actions_top: Float32

    def __init__(out self, width: Float32 = 390, height: Float32 = 844,
                 top_inset: Float32 = 0, bottom_inset: Float32 = 0):
        self.left = 20
        self.top = max(top_inset, 0) + 12
        self.width = max(width - 40, 1)
        self.stage_top = self.top + 94
        # Compact frames keep the weight usable while respecting bottom inset.
        var usable_bottom = max(self.top + 286, height - max(bottom_inset, 0) - 12)
        self.actions_top = usable_bottom - 48
        self.slider_top = self.actions_top - 44
        self.damping_top = self.slider_top - 34
        self.stage_height = max(Float32(80), self.damping_top - 12 - self.stage_top)
