"""Portable app transitions, independent of a presenter or native widgets."""
from std.testing import assert_equal, assert_true
from moxi.accessibility import ACTION_PRESS, ACTION_INCREMENT, ACTION_DECREMENT
from moxi.app_host import ACTION, SEMANTIC_ACTION, is_button_press, TOUCH_BEGIN, TOUCH_UPDATE, TOUCH_END, POINTER_CANCEL
from spring_model import (
    SpringModel, SpringLayout, SPRING_DAMPING, SPRING_PLUCK, SPRING_RESET,
)
from counter_model import CounterModel, COUNTER_INCREMENT, COUNTER_RESET


def near(actual: Float32, expected: Float32) raises:
    assert_true(abs(actual - expected) < 0.00001)


def main() raises:
    assert_true(is_button_press(ACTION, 0))
    assert_true(is_button_press(SEMANTIC_ACTION, ACTION_PRESS))
    assert_true(not is_button_press(SEMANTIC_ACTION, ACTION_INCREMENT))
    var counter = CounterModel()
    for _ in range(12):
        counter.action(COUNTER_INCREMENT)
    assert_equal(counter.counter.count, 12)
    counter.action(-1)
    assert_equal(counter.counter.count, 12)
    counter.action(COUNTER_RESET)
    assert_equal(counter.counter.count, 0)

    var spring = SpringModel()
    spring.control(ACTION, SPRING_DAMPING, 0.96)
    spring.control(SEMANTIC_ACTION, SPRING_DAMPING, ACTION_INCREMENT)
    near(spring.damping, 1)
    spring.control(SEMANTIC_ACTION, SPRING_DAMPING, ACTION_DECREMENT)
    spring.control(SEMANTIC_ACTION, SPRING_DAMPING, ACTION_PRESS)
    near(spring.damping, 0.9)
    spring.control(SEMANTIC_ACTION, SPRING_RESET, ACTION_PRESS)
    near(spring.damping, 0.28)
    spring.control(SEMANTIC_ACTION, SPRING_PLUCK, ACTION_PRESS)
    near(spring.displacement, 0.95)
    spring.advance(1)
    near(spring.velocity, -1.52)
    near(spring.displacement, 0.8993333)
    var unchanged = spring.displacement
    spring.advance(-1)
    near(spring.displacement, unchanged)
    spring.action(SPRING_DAMPING, 2)
    near(spring.damping, 1)
    spring.action(SPRING_DAMPING, -1)
    near(spring.damping, 0)
    spring.action(SPRING_RESET, 0)
    near(spring.damping, 0.28)
    near(spring.displacement, 0)
    near(spring.velocity, 0)

    # A grab preserves the offset from center and belongs to one pointer.
    spring.input(TOUCH_BEGIN, 7, 150, 234, 300, 400)
    assert_true(spring.dragging)
    spring.input(TOUCH_UPDATE, 8, 150, 330, 300, 400)
    near(spring.displacement, 0)
    spring.input(TOUCH_UPDATE, 7, 150, 300, 300, 400)
    near(spring.displacement, 66.0 / 112)
    unchanged = spring.displacement
    spring.advance(0.03)
    near(spring.displacement, unchanged)
    spring.input(POINTER_CANCEL, 7, 150, 900, 300, 400)
    assert_true(not spring.dragging)
    near(spring.displacement, unchanged)
    spring.advance(0.03)
    assert_true(spring.displacement < unchanged)

    spring.reset()
    spring.input(TOUCH_BEGIN, 1, 20, 20, 300, 400)
    assert_true(not spring.dragging)
    spring.input(TOUCH_BEGIN, 1, 150, 224, 300, 400)
    spring.input(TOUCH_UPDATE, 1, 150, 900, 300, 400)
    near(spring.displacement, 1)
    spring.input(TOUCH_END, 1, 150, 900, 300, 400)
    assert_true(not spring.dragging)
    for _ in range(1200):
        spring.advance(1.0 / 60)
    near(spring.displacement, 0)
    near(spring.velocity, 0)

    var light = SpringModel()
    var heavy = SpringModel()
    light.action(SPRING_DAMPING, 0)
    heavy.action(SPRING_DAMPING, 1)
    light.pluck()
    heavy.pluck()
    var light_peak: Float32 = 0
    var heavy_peak: Float32 = 0
    for frame in range(120):
        light.advance(1.0 / 60)
        heavy.advance(1.0 / 60)
        if frame >= 60:
            light_peak = max(light_peak, abs(light.displacement))
            heavy_peak = max(heavy_peak, abs(heavy.displacement))
    assert_true(light_peak > 0.2)
    assert_true(heavy_peak < light_peak * 0.1)

    var portrait = SpringLayout(402, 874, 62, 34)
    near(portrait.stage_top, 168)
    near(portrait.actions_top + 48, 828)
    var landscape = SpringLayout(844, 390, 0, 21)
    near(landscape.actions_top + 48, 357)
    assert_true(landscape.stage_height > 0)
    assert_true(landscape.stage_top + landscape.stage_height < landscape.damping_top)
    print("Portable spring and counter model tests passed")
