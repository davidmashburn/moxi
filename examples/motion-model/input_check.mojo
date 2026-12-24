"""Route real control and canvas events through the mounted app without a window."""
from std.testing import assert_equal, assert_true
from moxi import App, Point, Rect
from moxi.event import (
    Event, PointerEvent, DragEvent, KeyEvent,
    POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND, POINTER_CANCEL_KIND,
    DRAG_BEGIN_KIND, DRAG_UPDATE_KIND, DROP_KIND,
    KEY_TAB, KEY_SPACE, KEY_Z, MOD_COMMAND, MOD_SHIFT,
)
from editor import MotionEditor, Command, CANVAS, knot_point

comptime Mounted = App[MotionEditor]


def center(app: Mounted, command: Command) raises -> Point:
    var b = app.view.bounds_for(command.value)
    var p = Point(b.x + b.width / 2, b.y + b.height / 2)
    assert_equal(app.runtime.hit_test(p), command.value)
    return p


def click(mut app: Mounted, p: Point):
    _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, p)))
    _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, p)))


def check_selection(bounds: Rect) raises:
    var app = Mounted(MotionEditor(), bounds)
    var formalize = center(app, Command.FORMALIZE)
    click(app, formalize)
    var original = app.component.studio.doc
    var revision = app.component.studio.revision
    var canvas = app.view.bounds_for(CANVAS)
    # Select a different knot first, then click slightly off the handle center.
    click(app, knot_point(canvas, 2, original.target[2]))
    assert_equal(app.component.studio.knot, 2)
    var p = knot_point(canvas, 3, original.target[3])
    p.y += 2
    click(app, p)
    assert_equal(app.component.studio.knot, 3)
    assert_true(not app.component.pointer_drag and not app.component.studio.dragging)
    assert_equal(len(app.component.studio.draft), 0)
    assert_equal(app.component.studio.revision, revision)
    assert_equal(len(app.component.studio.undo_stack), 1)
    assert_equal(app.component.studio.doc.target, original.target)

    for _ in range(40):
        if app.runtime.focus_id() == Command.TARGET_UP.value:
            break
        _ = app.dispatch(Event(KeyEvent(KEY_TAB)))
    assert_equal(app.runtime.focus_id(), Command.TARGET_UP.value)
    _ = app.dispatch(Event(KeyEvent(KEY_SPACE)))
    var expected = original.target.copy()
    expected[3] += 5
    assert_equal(app.component.studio.draft, expected)
    var accept = center(app, Command.APPLY)
    _ = app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, accept)))
    assert_equal(app.component.studio.draft, expected)
    click(app, accept)
    assert_equal(app.component.studio.doc.target, expected)
    assert_true(app.component.studio.doc.parameters == original.parameters)
    assert_equal(app.component.studio.revision, revision + 1)
    assert_equal(len(app.component.studio.undo_stack), 2)
    _ = app.dispatch(Event(KeyEvent(KEY_Z, MOD_COMMAND)))
    assert_equal(app.component.studio.doc.target, original.target)
    click(app, p)
    assert_equal(len(app.component.studio.redo_stack), 1)
    _ = app.dispatch(Event(KeyEvent(KEY_Z, MOD_COMMAND | MOD_SHIFT)))
    assert_equal(app.component.studio.doc.target, expected)


def check_drop(bounds: Rect) raises:
    var app = Mounted(MotionEditor(), bounds)
    var formalize = center(app, Command.FORMALIZE)
    click(app, formalize)
    var canvas = app.view.bounds_for(CANVAS)
    var start = knot_point(canvas, 3, 60)
    var moved = knot_point(canvas, 3, 80)
    var original = app.component.studio.doc
    for cancel in [
        Event(PointerEvent(POINTER_CANCEL_KIND, moved)),
        Event(KeyEvent(KEY_Z, MOD_COMMAND)),
    ]:
        _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, start)))
        _ = app.dispatch(Event(DragEvent(DRAG_BEGIN_KIND, moved)))
        _ = app.dispatch(cancel)
        _ = app.dispatch(Event(DragEvent(DROP_KIND, moved)))
        assert_true(not app.component.pointer_drag and not app.component.studio.dragging)
        assert_equal(app.component.studio.doc.target, original.target)
        assert_equal(len(app.component.studio.undo_stack), 1)

    for release in [95, 150, -50]:
        var revision = app.component.studio.revision
        _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, start)))
        _ = app.dispatch(Event(DragEvent(DRAG_BEGIN_KIND, moved)))
        _ = app.dispatch(Event(DragEvent(DRAG_UPDATE_KIND, moved)))
        assert_true(abs(app.component.studio.draft[3] - 80) < 0.001)
        assert_equal(app.component.studio.doc.target, original.target)
        # Drift horizontally and beyond the plot without changing the captured knot.
        var end = knot_point(canvas, 4, Float64(release))
        _ = app.dispatch(Event(DragEvent(DROP_KIND, end)))
        assert_true(not app.component.pointer_drag and not app.component.studio.dragging)
        var expected = Float64(max(-20, min(120, release)))
        assert_true(abs(app.component.studio.doc.target[3] - expected) < 0.001)
        assert_equal(app.component.studio.doc.target[4], original.target[4])
        assert_true(app.component.studio.doc.parameters == original.parameters)
        assert_equal(app.component.studio.revision, revision + 1)
        assert_equal(len(app.component.studio.undo_stack), 2)
        _ = app.dispatch(Event(KeyEvent(KEY_Z, MOD_COMMAND)))
        assert_equal(app.component.studio.doc.target, original.target)


def main() raises:
    for bounds in [Rect(0, 0, 1120, 860), Rect(0, 0, 960, 760)]:
        check_selection(bounds)
        check_drop(bounds)
    print("PASS: routed click, nudge, hover, commit, undo/redo and final drop")
