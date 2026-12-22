"""Hosted catalog pointer and native-action routing through shared dispatch helpers."""

from std.testing import assert_equal

from moxi import ButtonControl, ColumnView, Event, Rect
from moxi import app_host
from moxi.component import Component
from moxi.event import (
    CLICK_KIND, POINTER_CANCEL_KIND, POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND,
)
from moxi.hosted_component import (
    HostedPointerCapture,
    dispatch_component_action,
    dispatch_component_pointer,
)
from moxi.geometry import Point


struct InputTapState(Component):
    var taps: Int
    var moves: Int
    var downs: Int

    def __init__(out self):
        self.taps = 0
        self.moves = 0
        self.downs = 0

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 8.0, 4.0)
        view.add(ButtonControl(7, "Tap", 36.0).node())
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        _ = view
        if event.target != 7:
            return False
        if event.kind == POINTER_DOWN_KIND:
            self.downs += 1
            return True
        if event.kind == POINTER_MOVE_KIND:
            self.moves += 1
            return True
        if event.kind == CLICK_KIND:
            self.taps += 1
            return True
        return False


struct DualButtonState(Component):
    var taps_one: Int
    var taps_two: Int

    def __init__(out self):
        self.taps_one = 0
        self.taps_two = 0

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 8.0, 4.0)
        view.add(ButtonControl(7, "One", 36.0).node())
        view.add(ButtonControl(8, "Two", 36.0).node())
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        _ = view
        if event.kind != CLICK_KIND:
            return False
        if event.target == 7:
            self.taps_one += 1
            return True
        if event.target == 8:
            self.taps_two += 1
            return True
        return False


struct DragTapState(Component):
    var taps: Int

    def __init__(out self):
        self.taps = 0

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 8.0, 4.0)
        view.add(ButtonControl(7, "Tap", 36.0).node())
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        _ = view
        if event.target == 7 and event.kind == CLICK_KIND:
            self.taps += 1
            return True
        return False


struct CanvasInputState(Component):
    var action_id: Int
    var enabled: Bool
    var clicks: Int
    var ups: Int
    var cancels: Int
    var last_action: Int
    var last_pointer: Int
    var last_point: Point

    def __init__(out self, action_id: Int = -1):
        self.action_id = action_id
        self.enabled = True
        self.clicks = 0
        self.ups = 0
        self.cancels = 0
        self.last_action = -1
        self.last_pointer = -1
        self.last_point = Point(0.0, 0.0)

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 8.0, 4.0)
        view.add_canvas(7, "Canvas", 60.0)
        view.set_action(7, self.action_id)
        view.set_enabled(7, self.enabled)
        view.add(ButtonControl(8, "Other target", 36.0).node())
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        _ = view
        if event.target != 7:
            return False
        if event.kind == CLICK_KIND:
            self.clicks += 1
            self.last_action = event.action_id
            self.last_pointer = event.pointer_id
            self.last_point = event.position
        elif event.kind == POINTER_UP_KIND:
            self.ups += 1
        elif event.kind == POINTER_CANCEL_KIND:
            self.cancels += 1
        return True


def _canvas_pointer(
    mut state: CanvasInputState, mut capture: HostedPointerCapture,
    bounds: Rect, kind: Int32, point: Point,
):
    _ = dispatch_component_pointer(
        state, bounds, kind, 31, point.x, point.y, capture,
    )


def _check_canvas_input() raises:
    var bounds = Rect(0.0, 0.0, 200.0, 160.0)
    var raw = CanvasInputState()
    var view = raw.build(bounds)
    var point = _button_point(view, 7)
    var other = _button_point(view, 8)
    var capture = HostedPointerCapture()
    _canvas_pointer(raw, capture, bounds, app_host.TOUCH_BEGIN, point)
    _canvas_pointer(raw, capture, bounds, app_host.TOUCH_END, point)
    assert_equal(raw.clicks, 0)
    assert_equal(raw.ups, 1)

    var clickable = CanvasInputState(701)
    var release = Point(point.x + 2.0, point.y + 1.0)
    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_BEGIN, point)
    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_END, release)
    assert_equal(clickable.clicks, 1)
    # A tap has one terminal event, as in App. An up before click would let
    # popup dismissal release its input guard before the underlying click.
    assert_equal(clickable.ups, 0)
    assert_equal(clickable.last_action, 701)
    assert_equal(clickable.last_pointer, 31)
    assert_equal(clickable.last_point.x, release.x)
    assert_equal(clickable.last_point.y, release.y)
    assert_equal(capture.captured_target(31), -1)

    # Crossing the drag threshold remains ineligible after returning home.
    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_BEGIN, point)
    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_UPDATE, Point(point.x + 20.0, point.y))
    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_UPDATE, point)
    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_END, point)
    assert_equal(clickable.clicks, 1)
    assert_equal(clickable.ups, 1)

    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_BEGIN, point)
    _canvas_pointer(clickable, capture, bounds, app_host.POINTER_CANCEL, point)
    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_END, point)
    assert_equal(clickable.clicks, 1)
    assert_equal(clickable.cancels, 1)
    assert_equal(capture.captured_target(31), -1)

    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_BEGIN, point)
    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_END, other)
    assert_equal(clickable.clicks, 1)

    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_BEGIN, point)
    clickable.enabled = False
    _canvas_pointer(clickable, capture, bounds, app_host.TOUCH_END, point)
    assert_equal(clickable.clicks, 1)

    var zero_action = CanvasInputState(0)
    _canvas_pointer(zero_action, capture, bounds, app_host.TOUCH_BEGIN, point)
    _canvas_pointer(zero_action, capture, bounds, app_host.TOUCH_END, point)
    assert_equal(zero_action.clicks, 1)
    assert_equal(zero_action.last_action, 0)


def _button_point(view: ColumnView, id: Int) -> Point:
    var bounds = view.bounds_for(id)
    return Point(bounds.x + 2.0, bounds.y + 2.0)


def _tap(
    mut state: InputTapState,
    bounds: Rect,
    mut capture: HostedPointerCapture,
    pid: Int32,
    point: Point,
):
    _ = dispatch_component_pointer(
        state, bounds, app_host.TOUCH_BEGIN, pid, point.x, point.y, capture,
    )
    _ = dispatch_component_pointer(
        state, bounds, app_host.TOUCH_UPDATE, pid, point.x + 1.0, point.y + 1.0, capture,
    )
    _ = dispatch_component_pointer(
        state, bounds, app_host.TOUCH_END, pid, point.x, point.y, capture,
    )


def main() raises:
    _check_canvas_input()
    var state = InputTapState()
    var bounds = Rect(0.0, 0.0, 200.0, 120.0)
    var capture = HostedPointerCapture()
    var view = state.build(bounds)
    var tap = _button_point(view, 7)
    if view.hit_test(tap) != 7:
        print("FAIL hosted input hit-test at button")
        return
    _tap(state, bounds, capture, 3, tap)
    _ = dispatch_component_action(state, bounds, 7)
    if state.downs != 1 or state.moves != 1 or state.taps != 2:
        print(
            "FAIL hosted input downs=", state.downs,
            " moves=", state.moves,
            " taps=", state.taps,
        )
        return

    var dual = DualButtonState()
    var dual_bounds = Rect(0.0, 0.0, 220.0, 160.0)
    var dual_view = dual.build(dual_bounds)
    var capture_a = HostedPointerCapture()
    var capture_b = HostedPointerCapture()
    var one = _button_point(dual_view, 7)
    var two = _button_point(dual_view, 8)
    _ = dispatch_component_pointer(
        dual, dual_bounds, app_host.TOUCH_BEGIN, 11, one.x, one.y, capture_a,
    )
    _ = dispatch_component_pointer(
        dual, dual_bounds, app_host.TOUCH_BEGIN, 12, two.x, two.y, capture_a,
    )
    _ = dispatch_component_pointer(
        dual, dual_bounds, app_host.TOUCH_UPDATE, 11, one.x + 2.0, one.y, capture_a,
    )
    _ = dispatch_component_pointer(
        dual, dual_bounds, app_host.TOUCH_UPDATE, 12, two.x + 2.0, two.y, capture_a,
    )
    _ = dispatch_component_pointer(
        dual, dual_bounds, app_host.TOUCH_END, 11, one.x, one.y, capture_a,
    )
    _ = dispatch_component_pointer(
        dual, dual_bounds, app_host.TOUCH_END, 12, two.x, two.y, capture_a,
    )
    if dual.taps_one != 1 or dual.taps_two != 1:
        print("FAIL dual pointer taps=", dual.taps_one, dual.taps_two)
        return

    _ = dispatch_component_pointer(
        dual, dual_bounds, app_host.TOUCH_BEGIN, 3, one.x, one.y, capture_b,
    )
    _ = dispatch_component_pointer(
        dual, dual_bounds, app_host.POINTER_CANCEL, 3, one.x, one.y, capture_b,
    )
    _ = dispatch_component_pointer(
        dual, dual_bounds, app_host.TOUCH_END, 3, one.x, one.y, capture_b,
    )
    if dual.taps_one != 1 or dual.taps_two != 1:
        print("FAIL cancel leaked click taps=", dual.taps_one)
        return

    var drag = DragTapState()
    var drag_bounds = Rect(0.0, 0.0, 200.0, 120.0)
    var drag_view = drag.build(drag_bounds)
    var drag_capture = HostedPointerCapture()
    var btn = _button_point(drag_view, 7)
    _ = dispatch_component_pointer(
        drag, drag_bounds, app_host.TOUCH_BEGIN, 5, btn.x, btn.y, drag_capture,
    )
    _ = dispatch_component_pointer(
        drag, drag_bounds, app_host.TOUCH_UPDATE, 5, btn.x + 20.0, btn.y, drag_capture,
    )
    _ = dispatch_component_pointer(
        drag, drag_bounds, app_host.TOUCH_UPDATE, 5, btn.x, btn.y, drag_capture,
    )
    _ = dispatch_component_pointer(
        drag, drag_bounds, app_host.TOUCH_END, 5, btn.x, btn.y, drag_capture,
    )
    if drag.taps != 0:
        print("FAIL drag-return spurious tap count=", drag.taps)
        return

    # ABI id distinctness survives the hosted dispatch path.
    _ = dispatch_component_pointer(
        state, bounds, app_host.TOUCH_BEGIN, 99, tap.x, tap.y, capture,
    )
    if capture.captured_target(99) != 7:
        print("FAIL pointer id 99 capture target=", capture.captured_target(99))
        return
    _ = dispatch_component_pointer(
        state, bounds, app_host.POINTER_CANCEL, 99, tap.x, tap.y, capture,
    )
    if capture.captured_target(99) != -1:
        print("FAIL pointer id not cleared after cancel")
        return

    print("PASS hosted component input routing")
