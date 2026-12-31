"""Pointer regressions using the published window semantics."""

from std.testing import assert_equal, assert_false, assert_true
from moxi.event import Event, PointerEvent, POINTER_DOWN_KIND, POINTER_UP_KIND
from moxi.geometry import Point, Size
from moxi.frame import SurfaceMetrics
from panel import IDLE
from replica import LEFT_WING
from view import View, WIDTH, HEIGHT
from workspace import Workspace, A_LEFT, B_LEFT, LINK, SUGGEST, REFRESH, CONFIRM, RESTORE_LEFT, TEAL


@no_inline
def gestures(svg: String) raises:
    var app = Workspace()
    var view = View(svg)
    var metrics = SurfaceMetrics(Size(WIDTH, HEIGHT))
    app.dispatch(SUGGEST, 0, 0)
    app.dispatch(A_LEFT, 0, 0)
    var frame = view.frame(app, metrics)
    assert_false(frame.semantics.node_for_id(CONFIRM).enabled)
    assert_true(frame.semantics.node_for_id(REFRESH).focused)
    var box = frame.semantics.node_for_id(REFRESH).bounds
    var point = Point(box.x + 15, box.y + 15)
    for click in range(2):
        assert_equal(view.input.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)), frame.semantics), IDLE)
        var action = view.input.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)), frame.semantics)
        if not click:
            assert_equal(action, REFRESH)
            app.dispatch(action, view.shown, view.generation)
            frame = view.frame(app, metrics)
        else:
            assert_equal(action, IDLE)
    assert_true(frame.semantics.node_for_id(CONFIRM).enabled)
    assert_equal(app.a.replica.color(LEFT_WING), TEAL)
    assert_true(app.a.pending > 0)
    assert_true(app.a.reject(view.shown))

    app.dispatch(B_LEFT, 0, 0)
    app.dispatch(LINK, 0, 0)
    frame = view.frame(app, metrics)
    box = frame.semantics.node_for_id(RESTORE_LEFT).bounds
    point = Point(box.x + 12, box.y + 12)
    assert_equal(view.input.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)), frame.semantics), IDLE)
    assert_equal(view.input.pressed, RESTORE_LEFT)
    # A keyboard shortcut can change focus without ending the held press.
    view.input.focus = LINK
    for action in [LINK, A_LEFT, A_LEFT, B_LEFT, B_LEFT, LINK]:
        app.dispatch(action, view.shown, view.generation)
        frame = view.frame(app, metrics)
    assert_true(app.left.available)
    assert_equal(view.input.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)), frame.semantics), IDLE)
    print("PASS double-click on Refresh and held gesture across reconnect")
