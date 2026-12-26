"""Hidden AppKit callback replay for the production formula application."""

from std.ffi import external_call
from std.memory import Pointer
from std.os import mkdir
from std.sys import argv
from std.testing import assert_equal, assert_false, assert_true
from moxi.event import (
    Event, TEXT_INPUT_KIND, POINTER_DOWN_KIND, POINTER_UP_KIND, KEY_TAB, KEY_ENTER, KEY_SPACE,
    KEY_Z, KEY_BACKSPACE, KEY_DELETE, MOD_COMMAND, MOD_SHIFT, POINTER_CANCEL_KIND, DRAG_BEGIN_KIND, DRAG_UPDATE_KIND, DROP_KIND, FOCUS_KIND,
)
from moxi.geometry import Rect
from ymo.doc import can_undo, can_redo, snapshot, equal_snapshots, stop_capturing
from formula import LEFT, RIGHT, EDITOR, SUM, MEAN, SUM_SQUARES, MEAN_SQUARES, PENDING
from formula_live import (
    FormulaApp, LivePane, edit_formula, VALUE, CONNECTION, UNDO, REDO, PEER,
    WIDTH, HEIGHT, EVALUATION_DELAY, MAX_IDLE_WAIT, INVALID, INVALID_VALUE,
    SELECTION_UNAVAILABLE, SELECTION_COMMITTED, SELECTION_MARKED, SELECTION_OUT_OF_SYNC,
)

def select(mut pane: LivePane, start: Int, end: Int) raises:
    pane.window.activate()
    external_call["moxi_formula_select", NoneType](Int32(start), Int32(end))

@no_inline
def type_native(mut app: FormulaApp, owner: Int, text: String, replace: Bool = False) raises:
    if owner == LEFT:
        app.left.window.activate()
    else:
        app.right.window.activate()
    var value = text
    if replace:
        external_call["moxi_formula_replace", NoneType](value.as_c_string_span().ptr())
    else:
        external_call["moxi_formula_insert", NoneType](value.as_c_string_span().ptr())
    app.drain()
    app.render()

@no_inline
def key_native(mut app: FormulaApp, owner: Int, key: Int, modifiers: Int = 0) raises:
    if owner == LEFT:
        app.left.window.activate()
    else:
        app.right.window.activate()
    if (modifiers & MOD_COMMAND) != 0:
        external_call["moxi_replay_dispatch_key", NoneType](Int32(key), Int32(modifiers))
    else:
        external_call["moxi_replay_key", NoneType](Int32(key), Int32(modifiers))
    app.drain()
    app.render()

@no_inline
def queue_pointer(mut app: FormulaApp, owner: Int, target: Int) raises:
    var bounds = Rect(0, 0, 0, 0)
    if owner == LEFT:
        app.left.window.activate()
        for i in range(app.left.view.runtime.widget_count()):
            var widget = app.left.view.runtime.widget(i)
            if widget.id == target:
                bounds = widget.bounds
    else:
        app.right.window.activate()
        for i in range(app.right.view.runtime.widget_count()):
            var widget = app.right.view.runtime.widget(i)
            if widget.id == target:
                bounds = widget.bounds
    assert_true(bounds.width > 0)
    external_call["moxi_replay_pointer", NoneType](Int32(POINTER_DOWN_KIND), bounds.x+20, bounds.y+bounds.height/2, Int32(0), Int32(1))
    external_call["moxi_replay_pointer", NoneType](Int32(POINTER_UP_KIND), bounds.x+20, bounds.y+bounds.height/2, Int32(0), Int32(1))

@no_inline
def pointer(mut app: FormulaApp, owner: Int, target: Int) raises:
    queue_pointer(app, owner, target)
    app.drain()
    app.render()

@no_inline
def queue_text(mut app: FormulaApp, owner: Int, text: String) raises:
    if owner == LEFT:
        app.left.window.activate()
    else:
        app.right.window.activate()
    var value = text
    external_call["moxi_formula_replace", NoneType](value.as_c_string_span().ptr())

@no_inline
def captures(mut app: FormulaApp, directory: String, name: String) raises:
    app.render()
    app.left.window.activate()
    var path = String(directory, "/", name, "-left.png")
    assert_equal(external_call["moxi_replay_capture", Int32](path.as_c_string_span().ptr()), 1)
    app.right.window.activate()
    path = String(directory, "/", name, "-right.png")
    assert_equal(external_call["moxi_replay_capture", Int32](path.as_c_string_span().ptr()), 1)
    print(name, "left=", app.left.view.field.text, "right=", app.right.view.field.text, "values=", app.left.view.output, app.right.view.output)

@no_inline
def morning(mut app: FormulaApp, directory: String) raises:
    _ = mkdir(directory)
    app.drain()
    app.advance(EVALUATION_DELAY)
    captures(app, directory, "00-initial")
    var left_frames = app.left.frames
    var right_frames = app.right.frames
    app.advance(MAX_IDLE_WAIT * 5)
    app.render()
    assert_equal(app.left.frames, left_frames)
    assert_equal(app.right.frames, right_frames)
    assert_equal(app.wait_seconds(), Float32(1))
    app.left.window.activate()
    external_call["moxi_replay_resize", NoneType](Float32(740), Float32(650))
    app.drain()
    captures(app, directory, "00-wide")
    app.left.window.activate()
    external_call["moxi_replay_resize", NoneType](Float32(WIDTH), Float32(HEIGHT))
    app.drain()
    app.render()
    pointer(app, LEFT, CONNECTION)
    pointer(app, LEFT, EDITOR)
    select(app.left, 0, 3)
    type_native(app, LEFT, "m")
    assert_equal(app.right.view.output, String(Float64(15)))
    type_native(app, LEFT, "e")
    assert_equal(app.right.view.output, String(Float64(15)))
    type_native(app, LEFT, "a")
    assert_equal(app.right.view.output, String(Float64(15)))
    type_native(app, LEFT, "n")
    assert_equal(app.right.view.output, String(Float64(15)))
    app.advance(EVALUATION_DELAY-1)
    assert_equal(app.left.view.output, PENDING)
    assert_equal(app.right.view.output, String(Float64(15)))
    app.advance(1)
    assert_equal(app.left.view.output, String(Float64(3)))
    assert_equal(app.right.view.output, String(Float64(15)))
    pointer(app, RIGHT, EDITOR)
    select(app.right, 3, 3)
    type_native(app, RIGHT, " of square")
    assert_equal(app.left.view.field.text, MEAN)
    assert_equal(app.right.view.field.text, SUM_SQUARES)
    assert_equal(app.left.pending, 4)
    assert_equal(app.right.pending, 1)
    assert_equal(app.left.view.output, String(Float64(3)))
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, String(Float64(3)))
    assert_equal(app.right.view.output, String(Float64(55)))
    captures(app, directory, "01-divergence")
    pointer(app, RIGHT, CONNECTION)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.field.text, MEAN_SQUARES)
    assert_equal(app.right.view.field.text, MEAN_SQUARES)
    assert_equal(app.left.view.output, String(Float64(11)))
    assert_equal(app.right.view.output, String(Float64(11)))
    assert_true(equal_snapshots(snapshot(app.left.view.doc), snapshot(app.right.view.doc)))
    captures(app, directory, "02-convergence")
    var old_job = app.left.view.submit(app.requests, app.data)
    assert_true(app.requests.complete(old_job.handle, payload=String(old_job.evaluate())))
    var old_result = app.requests.pop_ready()
    pointer(app, LEFT, VALUE)
    type_native(app, LEFT, "7", True)
    assert_equal(app.data.values[2], 7)
    assert_equal(app.left.view.output, PENDING)
    assert_equal(app.right.view.output, PENDING)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, String(Float64(19)))
    assert_equal(app.right.view.output, String(Float64(19)))
    assert_false(app.left.view.deliver(app.requests, app.data, old_job, old_result))
    assert_equal(app.left.view.output, String(Float64(19)))
    captures(app, directory, "03-input-seven")


@no_inline
def numeric_drafts(mut app: FormulaApp, directory: String) raises:
    print("checking numeric clear and invalid drafts")
    pointer(app, LEFT, VALUE)
    type_native(app, LEFT, "", True)
    assert_equal(app.left.value.text.count_codepoints(), 0)
    assert_equal(app.right.value.text.count_codepoints(), 0)
    assert_equal(app.left.view.output, INVALID_VALUE)
    assert_equal(app.right.view.output, INVALID_VALUE)
    var drafts: List[String] = ["invalid", "nan", "inf", "+", "-.", "1e99999", "7x", "７", "999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999"]
    for draft in drafts:
        type_native(app, LEFT, draft, True)
        assert_equal(app.left.value.text, draft)
        assert_equal(app.right.value.text, draft)
        assert_equal(app.left.view.output, INVALID_VALUE)
        assert_equal(app.right.view.output, INVALID_VALUE)
        assert_equal(app.data.values[2], 7)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, INVALID_VALUE)
    type_native(app, LEFT, "7", True)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, String(Float64(19)))
    assert_equal(app.right.view.output, String(Float64(19)))


@no_inline
def history_and_invalid(mut app: FormulaApp, directory: String) raises:
    print("checking author history and native deletion")
    # Document shortcuts work from a text field and are author-local.
    key_native(app, LEFT, KEY_Z, MOD_COMMAND)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.field.text, SUM_SQUARES)
    assert_equal(app.right.view.field.text, SUM_SQUARES)
    assert_equal(app.left.view.output, String(Float64(95)))
    assert_equal(app.right.view.output, String(Float64(95)))
    assert_true(can_undo(app.right.view.doc))
    captures(app, directory, "04-local-undo")
    key_native(app, LEFT, KEY_Z, MOD_COMMAND | MOD_SHIFT)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.field.text, MEAN_SQUARES)
    assert_equal(app.left.view.output, String(Float64(19)))
    # Invalid formula drafts hide both stale numeric projections immediately.
    pointer(app, LEFT, EDITOR)
    select(app.left, 14, 14)
    app.left.window.activate()
    external_call["moxi_formula_backspace", NoneType]()
    app.drain()
    assert_equal(app.left.view.field.text, "mean of squar")
    assert_equal(app.left.view.output, INVALID)
    app.render()
    key_native(app, LEFT, KEY_Z, MOD_COMMAND)
    assert_equal(app.left.view.field.text, MEAN_SQUARES)
    type_native(app, LEFT, "", True)
    assert_equal(app.left.view.field.text.count_codepoints(), 0)
    assert_equal(app.left.view.output, INVALID)
    key_native(app, LEFT, KEY_Z, MOD_COMMAND)
    assert_equal(app.left.view.field.text, MEAN_SQUARES)
    type_native(app, LEFT, "mean of", True)
    assert_equal(app.left.view.output, INVALID)
    assert_equal(app.right.view.output, INVALID)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, INVALID)
    key_native(app, LEFT, KEY_Z, MOD_COMMAND)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, String(Float64(19)))


@no_inline
def focus_transfer(mut app: FormulaApp, directory: String) raises:
    print("checking focus transfer, late notification, marked cancellation and viewer denial")
    # Queue a formula edit, transfer focus before dispatch, then queue valid
    # typing in the new numeric field. Targeted events keep their identity.
    pointer(app, LEFT, EDITOR)
    app.left.window.activate()
    external_call["moxi_formula_capture_owner", NoneType]()
    var queued_formula = String(MEAN)
    external_call["moxi_replay_replace_field_text", NoneType](queued_formula.as_c_string_span().ptr())
    _ = app.left.view.runtime.set_focus(VALUE)
    app.left.dirty = True
    app.render()
    app.left.window.activate()
    var queued_number = String("3")
    external_call["moxi_replay_replace_field_text", NoneType](queued_number.as_c_string_span().ptr())
    app.drain()
    assert_equal(app.left.view.field.text, MEAN)
    assert_equal(app.right.view.field.text, MEAN)
    assert_equal(app.data.values[2], 3)
    # Deliver an unchanged notification retained from before focus moved.
    # It references the reused field's current value and is a no-op.
    external_call["moxi_formula_late_notification", NoneType]()
    app.drain()
    assert_equal(app.left.view.field.text, MEAN)
    assert_equal(app.data.values[2], 3)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, String(Float64(3)))
    key_native(app, LEFT, KEY_Z, MOD_COMMAND)
    assert_equal(app.left.view.field.text, MEAN_SQUARES)
    pointer(app, LEFT, VALUE)
    type_native(app, LEFT, "7", True)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, String(Float64(19)))
    pointer(app, LEFT, EDITOR)
    app.left.window.activate()
    external_call["moxi_formula_capture_owner", NoneType]()
    external_call["moxi_formula_cancel_marked", NoneType]()
    app.drain()
    assert_equal(app.left.view.field.text, MEAN_SQUARES)
    app.left.view.can_write = False
    type_native(app, LEFT, "denied", True)
    assert_equal(app.left.view.field.text, MEAN_SQUARES)
    app.left.view.can_write = True
    app.render()


@no_inline
def replacement(mut app: FormulaApp, directory: String) raises:
    print("checking close during evaluation and replacement identity")
    # Close during evaluation, then deliver old work after replacement.
    var completed_before = app.left.view.submit(app.requests, app.data)
    assert_true(app.requests.complete(completed_before.handle, payload=String(completed_before.evaluate())))
    var result_before = app.requests.pop_ready()
    var before_close = app.left.view.submit(app.requests, app.data)
    var old_scope = app.left.view.scope
    var retired = app.left.window.handle
    pointer(app, RIGHT, PEER)
    assert_false(app.left.mounted)
    assert_true(app.right.mounted)
    assert_equal(app.right.view.output, String(Float64(19)))
    assert_false(app.requests.scope_is_active(old_scope))
    assert_false(app.requests.complete(before_close.handle, payload="-1"))
    pointer(app, RIGHT, PEER)
    assert_true(app.left.mounted)
    assert_true(app.left.window.handle != retired)
    assert_true(app.left.view.scope.id != old_scope.id)
    # A callback retaining the retired canvas cannot mutate its replacement.
    external_call["moxi_formula_edit_retired_owner", NoneType]()
    app.drain()
    assert_equal(app.left.view.field.text, MEAN_SQUARES)
    assert_false(app.left.view.deliver(app.requests, app.data, completed_before, result_before))
    app.advance(EVALUATION_DELAY)
    assert_equal(app.right.view.output, String(Float64(19)))
    assert_equal(app.left.view.output, String(Float64(19)))
    captures(app, directory, "05-reopened")


@no_inline
def reconnect(mut app: FormulaApp, directory: String) raises:
    # Repeated disconnect/reconnect is idempotent for document state.
    for _ in range(2):
        pointer(app, RIGHT, CONNECTION)
        assert_equal(app.left.view.output, String(Float64(19)))
        assert_equal(app.right.view.output, String(Float64(19)))
        pointer(app, RIGHT, CONNECTION)
        assert_equal(app.left.view.output, String(Float64(19)))
        assert_equal(app.right.view.output, String(Float64(19)))
        assert_equal(app.requests.pending_count(), 0)
    assert_true(equal_snapshots(snapshot(app.left.view.doc), snapshot(app.right.view.doc)))
    # Keyboard focus and button activation enter the same dispatch path.
    pointer(app, LEFT, VALUE)
    key_native(app, LEFT, KEY_TAB)
    assert_equal(app.left.view.runtime.focus_id(), CONNECTION)
    key_native(app, LEFT, KEY_SPACE)
    assert_false(app.connected)
    key_native(app, LEFT, KEY_ENTER)
    assert_true(app.connected)
    app.advance(EVALUATION_DELAY)
    app.left.window.activate()
    assert_equal(external_call["moxi_window_event_dropped_count", Int32](), 0)
    assert_equal(external_call["moxi_window_command_overflow_count", Int32](), 0)
    app.right.window.activate()
    assert_equal(external_call["moxi_window_event_dropped_count", Int32](), 0)
    assert_equal(external_call["moxi_window_command_overflow_count", Int32](), 0)
    app.left.close(app.requests)
    app.right.close(app.requests)
    assert_equal(app.requests.mounted_scope_count(), 0)
    assert_equal(app.requests.pending_count(), 0)
    assert_equal(app.requests.ready_count(), 0)
    print("PASS interactive native formula replay: pointer, keyboard, merge, local history, invalid draft, viewer, marked cancel, retired owner, stale evaluation")


@no_inline
def replay(mut app: FormulaApp, directory: String) raises:
    morning(app, directory)
    numeric_drafts(app, directory)
    history_and_invalid(app, directory)
    focus_transfer(app, directory)
    replacement(app, directory)
    reconnect(app, directory)



@no_inline
def selection_probe(mut app: FormulaApp) raises:
    app.advance(EVALUATION_DELAY)
    pointer(app, LEFT, EDITOR)
    type_native(app, LEFT, MEAN, True)
    app.advance(EVALUATION_DELAY)
    app.render()
    select(app.left, 2, 2)
    assert_equal(external_call["moxi_formula_selected_start", Int32](), 2)
    pointer(app, RIGHT, EDITOR)
    select(app.right, 4, 4)
    type_native(app, RIGHT, " of square")
    app.left.window.activate()
    var actual = external_call["moxi_formula_selected_start", Int32]()
    print("selection-only probe: native caret", actual, "expected 2; model", app.left.view.field.cursor)
    assert_equal(actual, 2)
    type_native(app, LEFT, "X")
    assert_equal(app.left.view.field.text, "meXan of square")
    assert_equal(app.right.view.field.text, "meXan of square")
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def selection_case(span: Bool, non_bmp: Bool, prefix: Bool) raises:
    var app = FormulaApp()
    pointer(app, LEFT, EDITOR)
    pointer(app, RIGHT, EDITOR)
    var base = String("m🚀ean") if non_bmp else String(MEAN)
    type_native(app, LEFT, base, True)
    app.advance(EVALUATION_DELAY)
    app.render()
    var first = 1 if span else (3 if non_bmp else 2)
    var last = 3 if span else first
    select(app.left, first, last)
    var before = snapshot(app.left.view.doc)
    var requests_before = app.requests.pending_count()
    var frames = app.left.frames
    app.drain()
    app.render()
    assert_true(equal_snapshots(before, snapshot(app.left.view.doc)))
    assert_equal(app.requests.pending_count(), requests_before)
    assert_equal(app.left.frames, frames)
    assert_equal(app.left.view.field.cursor, 3 if span else 2)
    select(app.right, 0 if prefix else (6 if non_bmp else 4), 0 if prefix else (6 if non_bmp else 4))
    type_native(app, RIGHT, "Q" if prefix else " of square")
    app.left.window.activate()
    assert_equal(external_call["moxi_formula_selected_start", Int32](), Int32(first+(1 if prefix else 0)))
    assert_equal(external_call["moxi_formula_selected_length", Int32](), Int32(last-first))
    type_native(app, LEFT, "X")
    var expected = String("mXn of square") if span else (String("Qm🚀Xean") if non_bmp else String("meXan of square"))
    assert_equal(app.left.view.field.text, expected)
    assert_equal(app.right.view.field.text, expected)
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def snapshot_status(mut pane: LivePane, key: Int, text: String) raises -> Int:
    pane.window.activate()
    var first = Int32(-55)
    var last = Int32(-66)
    var expected = text
    var status = external_call["moxi_window_text_editor_selection", Int32](Int32(key), expected.as_c_string_span().ptr(), Pointer(to=first), Pointer(to=last))
    if status != SELECTION_COMMITTED:
        assert_equal(first, -55)
        assert_equal(last, -66)
    return Int(status)

@no_inline
def selection_guards() raises:
    var app = FormulaApp()
    pointer(app, LEFT, EDITOR)
    select(app.left, 1, 1)
    assert_equal(snapshot_status(app.left, EDITOR, SUM), SELECTION_COMMITTED)
    assert_equal(snapshot_status(app.left, VALUE, SUM), SELECTION_UNAVAILABLE)
    assert_equal(snapshot_status(app.left, EDITOR, MEAN), SELECTION_OUT_OF_SYNC)
    queue_text(app, LEFT, MEAN)
    assert_equal(snapshot_status(app.left, EDITOR, SUM), SELECTION_OUT_OF_SYNC)
    assert_equal(app.left.view.field.text, SUM)
    app.drain()
    app.render()
    assert_equal(app.left.view.field.text, MEAN)
    select(app.left, 2, 2)
    pointer(app, LEFT, VALUE)
    assert_equal(snapshot_status(app.left, EDITOR, MEAN), SELECTION_UNAVAILABLE)
    pointer(app, RIGHT, EDITOR)
    select(app.right, 4, 4)
    type_native(app, RIGHT, " of square")
    assert_equal(app.left.view.field.cursor, 2)
    pointer(app, LEFT, EDITOR)
    app.left.window.activate()
    assert_equal(external_call["moxi_formula_selected_start", Int32](), 2)
    type_native(app, LEFT, "X")
    assert_equal(app.left.view.field.text, "meXan of square")
    assert_equal(app.right.view.field.text, "meXan of square")
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def marked_peer_update(commit: Bool) raises:
    var app = FormulaApp()
    pointer(app, LEFT, EDITOR)
    pointer(app, RIGHT, EDITOR)
    type_native(app, LEFT, MEAN, True)
    select(app.left, 2, 2)
    external_call["moxi_formula_start_marked", NoneType]()
    assert_equal(snapshot_status(app.left, EDITOR, MEAN), SELECTION_MARKED)
    select(app.right, 4, 4)
    type_native(app, RIGHT, " of square")
    assert_equal(app.left.view.field.text, MEAN)
    assert_equal(app.right.view.field.text, MEAN_SQUARES)
    app.left.window.activate()
    assert_equal(snapshot_status(app.left, EDITOR, MEAN), SELECTION_MARKED)
    external_call["moxi_formula_finish_marked", NoneType](Int32(1 if commit else 0))
    app.drain()
    app.render()
    var expected = String("meXan of square") if commit else String(MEAN_SQUARES)
    assert_equal(app.left.view.field.text, expected)
    assert_equal(app.right.view.field.text, expected)
    assert_false(app.reconcile_pending)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, INVALID if commit else String(Float64(11)))
    assert_equal(app.right.view.output, INVALID if commit else String(Float64(11)))
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def marked_numeric_peer_update(commit: Bool, close_marked: Bool = False, close_winner: Bool = False) raises:
    var app = FormulaApp()
    app.advance(EVALUATION_DELAY)
    app.render()
    var version = app.data.version
    pointer(app, LEFT, VALUE)
    pointer(app, RIGHT, VALUE)
    select(app.left, 0, 1)
    external_call["moxi_formula_start_marked", NoneType]()
    assert_equal(snapshot_status(app.left, VALUE, "3"), SELECTION_MARKED)
    type_native(app, RIGHT, "12", True)
    assert_equal(snapshot_status(app.left, VALUE, "3"), SELECTION_MARKED)
    assert_equal(app.data.values[2], 3)
    assert_equal(app.data.version, version)
    assert_equal(app.left.view.output, PENDING)
    assert_equal(app.right.view.output, PENDING)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, PENDING)
    assert_equal(app.right.view.output, PENDING)
    if close_marked:
        pointer(app, RIGHT, PEER)
        assert_false(app.left.mounted)
        assert_equal(app.right.value.text, "12")
        assert_equal(app.data.values[2], 12)
        assert_equal(app.data.version, version+1)
        app.advance(EVALUATION_DELAY)
        assert_equal(app.right.view.output, String(Float64(24)))
        pointer(app, RIGHT, PEER)
        app.advance(EVALUATION_DELAY)
        assert_equal(app.left.value.text, "12")
        assert_equal(app.left.view.output, String(Float64(24)))
    else:
        if close_winner:
            app.right.window.activate()
            external_call["moxi_window_close", NoneType]()
            app.drain()
            app.check_closed()
            app.render()
            assert_false(app.right.mounted)
            assert_equal(snapshot_status(app.left, VALUE, "3"), SELECTION_MARKED)
        app.left.window.activate()
        if commit:
            var number = String("7")
            external_call["moxi_formula_insert", NoneType](number.as_c_string_span().ptr())
        else:
            external_call["moxi_formula_finish_marked", NoneType](Int32(0))
        app.drain()
        app.render()
        assert_equal(app.left.value.text, "7" if commit else "12")
        assert_equal(app.right.value.text, "7" if commit else "12")
        assert_equal(app.data.values[2], Float64(7 if commit else 12))
        assert_equal(app.data.version, version+1)
        app.advance(EVALUATION_DELAY)
        var result = String(Float64(19 if commit else 24))
        assert_equal(app.left.view.output, result)
        if close_winner:
            pointer(app, LEFT, PEER)
            app.advance(EVALUATION_DELAY)
            assert_equal(app.right.value.text, "7" if commit else "12")
        assert_equal(app.right.view.output, result)
    assert_equal(app.requests.pending_count(), 0)
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def invalid_same_formula_reconnect() raises:
    var app = FormulaApp()
    app.advance(EVALUATION_DELAY)
    app.render()
    pointer(app, LEFT, EDITOR)
    type_native(app, LEFT, "mean of", True)
    pointer(app, RIGHT, VALUE)
    type_native(app, RIGHT, "7", True)
    app.advance(EVALUATION_DELAY)
    app.render()
    assert_equal(app.left.view.output, INVALID)
    assert_equal(app.right.view.output, INVALID)
    assert_equal(app.requests.pending_count(), 0)
    for _ in range(2):
        pointer(app, LEFT, CONNECTION)
        pointer(app, LEFT, CONNECTION)
        # Deliberately inspect before advance can repair the output gate.
        assert_equal(app.left.view.output, INVALID)
        assert_equal(app.right.view.output, INVALID)
        assert_equal(app.requests.pending_count(), 0)
        assert_equal(len(app.left.jobs), 0)
        assert_equal(len(app.right.jobs), 0)
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def queued_connected(reverse: Bool, numeric: Bool) raises:
    var app = FormulaApp()
    app.advance(EVALUATION_DELAY)
    app.render()
    pointer(app, LEFT, VALUE if numeric else EDITOR)
    pointer(app, RIGHT, VALUE if numeric else EDITOR)
    var left_text = String("12") if numeric else String(MEAN)
    var right_text = String("7") if numeric else String(SUM_SQUARES)
    if reverse:
        queue_text(app, RIGHT, right_text)
        queue_text(app, LEFT, left_text)
    else:
        queue_text(app, LEFT, left_text)
        queue_text(app, RIGHT, right_text)
    app.drain()
    app.render()
    print("queued concurrent", "numeric" if numeric else "formula", "reverse", reverse, app.left.view.field.text, app.right.view.field.text, app.left.value.text, app.right.value.text)
    if numeric:
        assert_equal(app.left.value.text, "7")
        assert_equal(app.right.value.text, "7")
        assert_equal(app.data.values[2], 7)
    else:
        assert_equal(app.left.view.field.text, MEAN_SQUARES)
        assert_equal(app.right.view.field.text, MEAN_SQUARES)
    app.advance(EVALUATION_DELAY)
    var expected = String(Float64(19)) if numeric else String(Float64(11))
    assert_equal(app.left.view.output, expected)
    assert_equal(app.right.view.output, expected)
    if not numeric:
        pointer(app, RIGHT, CONNECTION)
        pointer(app, RIGHT, CONNECTION)
        assert_equal(app.left.view.output, expected)
        assert_equal(app.right.view.output, expected)
        assert_equal(app.requests.pending_count(), 0)
        # Leaving the editor ends a local group; both groups remain distinct
        # after exchanging with the other author's suffix.
        pointer(app, LEFT, VALUE)
        pointer(app, LEFT, EDITOR)
        type_native(app, LEFT, SUM_SQUARES, True)
        pointer(app, LEFT, VALUE)
        pointer(app, LEFT, EDITOR)
        type_native(app, LEFT, MEAN_SQUARES, True)
        key_native(app, LEFT, KEY_Z, MOD_COMMAND)
        app.advance(EVALUATION_DELAY)
        assert_equal(app.left.view.output, String(Float64(55)))
        assert_equal(app.right.view.output, String(Float64(55)))
        key_native(app, LEFT, KEY_Z, MOD_COMMAND)
        app.advance(EVALUATION_DELAY)
        assert_equal(app.left.view.field.text, MEAN_SQUARES)
        assert_equal(app.left.view.output, String(Float64(11)))
        assert_equal(app.right.view.output, String(Float64(11)))
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def queued_disconnect() raises:
    var app = FormulaApp()
    app.advance(EVALUATION_DELAY)
    app.render()
    pointer(app, LEFT, EDITOR)
    pointer(app, RIGHT, EDITOR)
    queue_text(app, LEFT, MEAN)
    queue_text(app, RIGHT, SUM_SQUARES)
    queue_pointer(app, RIGHT, CONNECTION)
    app.drain()
    app.render()
    assert_false(app.connected)
    assert_equal(app.left.view.field.text, MEAN)
    assert_equal(app.right.view.field.text, SUM_SQUARES)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, String(Float64(3)))
    assert_equal(app.right.view.output, String(Float64(55)))
    pointer(app, LEFT, CONNECTION)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, String(Float64(11)))
    assert_equal(app.right.view.output, String(Float64(11)))
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def queued_undo() raises:
    var app = FormulaApp()
    app.advance(EVALUATION_DELAY)
    app.render()
    pointer(app, LEFT, EDITOR)
    type_native(app, LEFT, MEAN, True)
    pointer(app, RIGHT, EDITOR)
    app.left.window.activate()
    external_call["moxi_replay_dispatch_key", NoneType](Int32(KEY_Z), Int32(MOD_COMMAND))
    select(app.right, 4, 4)
    var suffix = String(" of square")
    external_call["moxi_formula_insert", NoneType](suffix.as_c_string_span().ptr())
    app.drain()
    app.render()
    assert_equal(app.left.view.field.text, SUM_SQUARES)
    assert_equal(app.right.view.field.text, SUM_SQUARES)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, String(Float64(55)))
    assert_equal(app.right.view.output, String(Float64(55)))
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def cancelled_press() raises:
    var app = FormulaApp()
    var bounds = Rect(0, 0, 0, 0)
    for i in range(app.left.view.runtime.widget_count()):
        var widget = app.left.view.runtime.widget(i)
        if widget.id == CONNECTION:
            bounds = widget.bounds
    app.left.window.activate()
    external_call["moxi_replay_pointer", NoneType](Int32(POINTER_DOWN_KIND), bounds.x+20, bounds.y+10, Int32(0), Int32(1))
    app.drain()
    assert_equal(app.left.view.runtime.pressed_view_id(), CONNECTION)
    app.left.window.activate()
    external_call["moxi_replay_inject", NoneType](Int32(FOCUS_KIND), Float32(0), Float32(0), Int32(0), Int32(0))
    app.drain()
    assert_equal(app.left.view.runtime.pressed_view_id(), -1)
    assert_true(app.connected)
    app.left.window.activate()
    external_call["moxi_replay_pointer", NoneType](Int32(POINTER_DOWN_KIND), bounds.x+20, bounds.y+10, Int32(0), Int32(1))
    external_call["moxi_replay_pointer", NoneType](Int32(DRAG_UPDATE_KIND), bounds.x+45, bounds.y+10, Int32(0), Int32(1))
    external_call["moxi_replay_pointer", NoneType](Int32(POINTER_UP_KIND), bounds.x+45, bounds.y+10, Int32(0), Int32(1))
    app.drain()
    app.render()
    assert_equal(app.left.view.runtime.pressed_view_id(), -1)
    assert_true(app.connected)
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def queued_peer_close() raises:
    var app = FormulaApp()
    app.advance(EVALUATION_DELAY)
    app.render()
    pointer(app, RIGHT, EDITOR)
    queue_text(app, RIGHT, MEAN)
    queue_pointer(app, LEFT, PEER)
    app.drain()
    app.render()
    assert_false(app.right.mounted)
    assert_equal(app.left.view.field.text, MEAN)
    assert_equal(app.right.view.field.text, MEAN)
    app.advance(EVALUATION_DELAY)
    assert_equal(app.left.view.output, String(Float64(3)))
    app.left.close(app.requests)



# Ordinary native insert, append and both deletion selectors. These tests keep
# X between original characters, so no same-position CRDT tie is involved.
comptime DUPLICATE_PREPEND = 0
comptime DUPLICATE_APPEND = 1
comptime DUPLICATE_BACKSPACE = 2
comptime DUPLICATE_DELETE = 3

@no_inline
def assert_queued_text(exact: Bool, text: String, start: Int, end: Int):
    var value=text
    external_call["moxi_formula_assert_text_event",NoneType](Int32(exact),value.as_c_string_span().ptr(),Int32(start),Int32(end))

@no_inline
def queue_duplicate(mut app: FormulaApp, owner: Int, operation: Int, emoji: Bool) raises:
    if owner == LEFT:
        app.left.window.activate()
    else:
        app.right.window.activate()
    external_call["moxi_formula_duplicate_operation",NoneType](Int32(operation),Int32(emoji))
    var text=String("") if operation >= DUPLICATE_BACKSPACE else (String("🚀") if emoji else String("a"))
    var start=2 if operation == DUPLICATE_APPEND else 0
    assert_queued_text(True,text,start,start+1 if operation >= DUPLICATE_BACKSPACE else start)

@no_inline
def queue_duplicate_marker(mut app: FormulaApp, owner: Int, emoji: Bool) raises:
    if owner == LEFT:
        select(app.left,2 if emoji else 1,2 if emoji else 1)
        app.left.window.activate()
    else:
        select(app.right,2 if emoji else 1,2 if emoji else 1)
        app.right.window.activate()
    var marker=String("X")
    external_call["moxi_formula_insert",NoneType](marker.as_c_string_span().ptr())
    assert_queued_text(True,"X",1,1)

@no_inline
def duplicate_edit_regression(emoji: Bool, operation: Int, swapped: Bool, reverse: Bool) raises:
    var app=FormulaApp()
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    var base=String("🚀🚀") if emoji else String("aa")
    # Whole-value replacements intentionally retain their original reducer.
    queue_text(app,LEFT,base)
    assert_queued_text(False,base,0,3)
    app.drain()
    app.render()
    stop_capturing(app.left.view.doc)
    stop_capturing(app.right.view.doc)
    pointer(app,LEFT,CONNECTION)
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    var owner=RIGHT if swapped else LEFT
    var marker=LEFT if swapped else RIGHT
    if reverse:
        queue_duplicate_marker(app,marker,emoji)
        queue_duplicate(app,owner,operation,emoji)
    else:
        queue_duplicate(app,owner,operation,emoji)
        queue_duplicate_marker(app,marker,emoji)
    # Render against the old model while native callbacks are still queued.
    # A partial payload must receive the same protection as a queued full value.
    app.left.dirty=True
    app.right.dirty=True
    app.render()
    var local=String("🚀") if emoji else String("a")
    if operation < DUPLICATE_BACKSPACE:
        local=String("🚀🚀🚀") if emoji else String("aaa")
    if owner == LEFT:
        app.left.window.activate()
    else:
        app.right.window.activate()
    external_call["moxi_formula_assert_native_text",NoneType](local.as_c_string_span().ptr())
    app.drain()
    app.render()
    pointer(app,LEFT,CONNECTION)
    var expected=String("X🚀") if emoji else String("Xa")
    if operation == DUPLICATE_PREPEND:
        expected=String("🚀🚀X🚀") if emoji else String("aaXa")
    elif operation == DUPLICATE_APPEND:
        expected=String("🚀X🚀🚀") if emoji else String("aXaa")
    assert_equal(app.left.view.field.text,expected)
    assert_equal(app.right.view.field.text,expected)
    pointer(app,owner,UNDO)
    var restored=String("🚀X🚀") if emoji else String("aXa")
    assert_equal(app.left.view.field.text,restored)
    assert_equal(app.right.view.field.text,restored)
    pointer(app,owner,REDO)
    assert_equal(app.left.view.field.text,expected)
    assert_equal(app.right.view.field.text,expected)
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def canvas_duplicate_delete(forward: Bool, emoji: Bool) raises:
    var app=FormulaApp()
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    type_native(app,LEFT,String("🚀🚀") if emoji else String("aa"),True)
    pointer(app,LEFT,CONNECTION)
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    select(app.left,0 if forward else (2 if emoji else 1),0 if forward else (2 if emoji else 1))
    app.drain()
    app.left.window.activate()
    external_call["moxi_formula_canvas_delete",NoneType](Int32(forward))
    app.drain()
    app.render()
    select(app.right,2 if emoji else 1,2 if emoji else 1)
    type_native(app,RIGHT,"X")
    pointer(app,LEFT,CONNECTION)
    assert_equal(app.left.view.field.text,String("X🚀") if emoji else String("Xa"))
    assert_equal(app.left.view.field.text,app.right.view.field.text)
    app.left.close(app.requests)
    app.right.close(app.requests)



@no_inline
def exact_editor_opt_in_guards() raises:
    var app = FormulaApp()
    pointer(app,LEFT,VALUE)
    select(app.left,0,0)
    var value = String("3")
    external_call["moxi_formula_insert",NoneType](value.as_c_string_span().ptr())
    assert_queued_text(False,"33",0,1)
    app.drain()
    app.render()
    assert_equal(app.left.value.text,"33")
    assert_equal(app.right.value.text,"33")
    pointer(app,LEFT,EDITOR)
    type_native(app,LEFT,"aa",True)
    pointer(app,LEFT,CONNECTION)
    pointer(app,LEFT,EDITOR)
    queue_duplicate(app,LEFT,DUPLICATE_PREPEND,False)
    # Keep a full-value fallback between two exact callbacks in one queue.
    queue_text(app,LEFT,"ab")
    assert_queued_text(False,"ab",0,3)
    select(app.left,0,0)
    value = String("Q")
    external_call["moxi_formula_insert",NoneType](value.as_c_string_span().ptr())
    assert_queued_text(True,"Q",0,0)
    app.left.dirty=True
    app.render()
    value=String("Qab")
    app.left.window.activate()
    external_call["moxi_formula_assert_native_text",NoneType](value.as_c_string_span().ptr())
    app.drain()
    app.render()
    assert_equal(app.left.view.field.text,"Qab")
    assert_equal(app.right.view.field.text,"aa")
    app.left.close(app.requests)
    app.right.close(app.requests)


@no_inline
def endpoint_replacement() raises:
    var app=FormulaApp()
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    type_native(app,LEFT,"aaaa",True)
    pointer(app,LEFT,CONNECTION)
    pointer(app,LEFT,EDITOR)
    select(app.left,0,2)
    var value=String("a")
    external_call["moxi_formula_insert",NoneType](value.as_c_string_span().ptr())
    assert_queued_text(True,"a",0,2)
    app.drain()
    app.render()
    pointer(app,RIGHT,EDITOR)
    select(app.right,3,3)
    type_native(app,RIGHT,"X")
    pointer(app,LEFT,CONNECTION)
    assert_equal(app.left.view.field.text,"aaXa")
    assert_equal(app.right.view.field.text,"aaXa")
    app.left.close(app.requests)
    app.right.close(app.requests)


@no_inline
def full_then_two_precise_edits() raises:
    var app = FormulaApp()
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    type_native(app,LEFT,"aa",True)
    stop_capturing(app.left.view.doc)
    stop_capturing(app.right.view.doc)
    pointer(app,LEFT,CONNECTION)
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    queue_text(app,LEFT,"ab")
    var value = String("a")
    for _ in range(2):
        select(app.left,0,0)
        external_call["moxi_formula_insert",NoneType](value.as_c_string_span().ptr())
        assert_queued_text(True,"a",0,0)
    queue_duplicate_marker(app,RIGHT,False)
    app.drain()
    app.render()
    assert_equal(app.left.view.field.text,"aaab")
    pointer(app,LEFT,CONNECTION)
    assert_equal(app.left.view.field.text,"aaaXb")
    assert_equal(app.right.view.field.text,"aaaXb")
    app.left.close(app.requests)
    app.right.close(app.requests)

@no_inline
def mismatched_native_base_falls_back() raises:
    var app = FormulaApp()
    pointer(app,LEFT,EDITOR)
    type_native(app,LEFT,"aaa",True)
    # Queue a full setter without changing native storage, as AX does. The
    # subsequent native range is based on aaa, while committed model is aaaaa.
    app.left.window.activate()
    external_call["moxi_formula_queue_full",NoneType]()
    select(app.left,0,0)
    var value = String("a")
    external_call["moxi_formula_insert",NoneType](value.as_c_string_span().ptr())
    assert_queued_text(True,"a",0,0)
    app.drain()
    app.render()
    # Legacy full payload aaaa replaces [0,3) of aaaaa, producing six a's.
    assert_equal(app.left.view.field.text,"aaaaaa")
    assert_equal(app.right.view.field.text,"aaaaaa")
    app.left.close(app.requests)
    app.right.close(app.requests)


@no_inline
def same_text_edit_is_noop() raises:
    var app = FormulaApp()
    pointer(app,LEFT,EDITOR)
    type_native(app,LEFT,"aa",True)
    stop_capturing(app.left.view.doc)
    stop_capturing(app.right.view.doc)
    app.left.window.activate()
    external_call["moxi_formula_same_text_noop",NoneType]()
    app.drain()
    var before = snapshot(app.left.view.doc)
    var event = Event()
    event.kind = TEXT_INPUT_KIND
    event.text = "a"
    event.replacement_start = 0
    event.replacement_end = 1
    assert_false(edit_formula(app.left.view,event,True))
    var after = snapshot(app.left.view.doc)
    assert_true(equal_snapshots(before,after))
    pointer(app,LEFT,UNDO)
    assert_equal(app.left.view.field.text,SUM)
    assert_equal(app.right.view.field.text,SUM)
    pointer(app,LEFT,REDO)
    assert_equal(app.left.view.field.text,"aa")
    assert_equal(app.right.view.field.text,"aa")
    app.left.close(app.requests)
    app.right.close(app.requests)


@no_inline
def selected_whole_edit_regression(emoji: Bool, swapped: Bool, reverse: Bool) raises:
    var app = FormulaApp()
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    type_native(app,LEFT,String("🚀🚀") if emoji else String("aa"),True)
    stop_capturing(app.left.view.doc)
    stop_capturing(app.right.view.doc)
    pointer(app,LEFT,CONNECTION)
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    var owner = RIGHT if swapped else LEFT
    var marker = LEFT if swapped else RIGHT
    var value = String("🚀🚀🚀") if emoji else String("aaa")
    if reverse:
        queue_duplicate_marker(app,marker,emoji)
    if owner == LEFT:
        select(app.left,0,4 if emoji else 2)
        app.left.window.activate()
    else:
        select(app.right,0,4 if emoji else 2)
        app.right.window.activate()
    external_call["moxi_formula_insert",NoneType](value.as_c_string_span().ptr())
    assert_queued_text(True,value,0,2)
    if not reverse:
        queue_duplicate_marker(app,marker,emoji)
    app.drain()
    app.render()
    pointer(app,LEFT,CONNECTION)
    var expected = String("X🚀🚀🚀") if emoji else String("Xaaa")
    assert_equal(app.left.view.field.text,expected)
    assert_equal(app.right.view.field.text,expected)
    pointer(app,owner,UNDO)
    var restored = String("🚀X🚀") if emoji else String("aXa")
    assert_equal(app.left.view.field.text,restored)
    assert_equal(app.right.view.field.text,restored)
    pointer(app,owner,REDO)
    assert_equal(app.left.view.field.text,expected)
    assert_equal(app.right.view.field.text,expected)
    app.left.close(app.requests)
    app.right.close(app.requests)


@no_inline
def prefix_delete_regression(emoji: Bool, command: Int, swapped: Bool, reverse: Bool) raises:
    var app = FormulaApp()
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    var base = String("🚀🚀 🚀🚀") if emoji else String("aa aa")
    type_native(app,LEFT,base,True)
    stop_capturing(app.left.view.doc)
    stop_capturing(app.right.view.doc)
    pointer(app,LEFT,CONNECTION)
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    var owner = RIGHT if swapped else LEFT
    var marker = LEFT if swapped else RIGHT
    if reverse:
        queue_prefix_marker(app,marker,emoji)
    if owner == LEFT:
        app.left.window.activate()
    else:
        app.right.window.activate()
    external_call["moxi_formula_prefix_delete",NoneType](Int32(command),Int32(emoji))
    assert_queued_text(True,"",0,3)
    if not reverse:
        queue_prefix_marker(app,marker,emoji)
    app.drain()
    app.render()
    pointer(app,LEFT,CONNECTION)
    var expected = String("🚀X🚀") if emoji else String("aXa")
    assert_equal(app.left.view.field.text,expected)
    assert_equal(app.right.view.field.text,expected)
    pointer(app,owner,UNDO)
    var restored = String("🚀🚀 🚀X🚀") if emoji else String("aa aXa")
    assert_equal(app.left.view.field.text,restored)
    assert_equal(app.right.view.field.text,restored)
    pointer(app,owner,REDO)
    assert_equal(app.left.view.field.text,expected)
    assert_equal(app.right.view.field.text,expected)
    app.left.close(app.requests)
    app.right.close(app.requests)


@no_inline
def queue_prefix_marker(mut app: FormulaApp, owner: Int, emoji: Bool) raises:
    var utf16 = 7 if emoji else 4
    if owner == LEFT:
        app.left.window.activate()
        select(app.left,utf16,utf16)
    else:
        app.right.window.activate()
        select(app.right,utf16,utf16)
    var marker = String("X")
    external_call["moxi_formula_insert",NoneType](marker.as_c_string_span().ptr())
    assert_queued_text(True,"X",4,4)


comptime MARKED_INSERT = 0
comptime MARKED_UNMARK = 1
comptime MARKED_CANCEL = 2

@no_inline
def marked_repeated_edit_regression(emoji: Bool, selected: Bool, action: Int, swapped: Bool) raises:
    var app = FormulaApp()
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    var base = String("🚀🚀") if emoji else String("aa")
    type_native(app,LEFT,base,True)
    stop_capturing(app.left.view.doc)
    stop_capturing(app.right.view.doc)
    pointer(app,LEFT,CONNECTION)
    assert_false(app.connected)
    pointer(app,LEFT,EDITOR)
    pointer(app,RIGHT,EDITOR)
    var owner = RIGHT if swapped else LEFT
    var marker = LEFT if swapped else RIGHT
    var value = String("🚀") if emoji else String("a")
    if selected:
        value = String("🚀🚀") if emoji else String("aa")
    var before_left = snapshot(app.left.view.doc)
    var before_right = snapshot(app.right.view.doc)
    if owner == LEFT:
        select(app.left,0,(2 if emoji else 1) if selected else 0)
    else:
        select(app.right,0,(2 if emoji else 1) if selected else 0)
    external_call["moxi_formula_mark_text",NoneType](value.as_c_string_span().ptr())
    app.drain()
    app.render()
    assert_equal(app.left.view.field.text,base)
    assert_equal(app.right.view.field.text,base)
    assert_true(equal_snapshots(before_left,snapshot(app.left.view.doc)))
    assert_true(equal_snapshots(before_right,snapshot(app.right.view.doc)))
    queue_duplicate_marker(app,marker,emoji)
    app.drain()
    app.render()
    if owner == LEFT:
        assert_equal(snapshot_status(app.left,EDITOR,base),SELECTION_MARKED)
    else:
        assert_equal(snapshot_status(app.right,EDITOR,base),SELECTION_MARKED)
    var before_finish_left = snapshot(app.left.view.doc)
    var before_finish_right = snapshot(app.right.view.doc)
    if action == MARKED_CANCEL:
        external_call["moxi_formula_finish_marked",NoneType](Int32(False))
    else:
        if action == MARKED_UNMARK:
            external_call["moxi_formula_unmark_text",NoneType]()
        else:
            assert_equal(action,MARKED_INSERT)
            external_call["moxi_formula_insert",NoneType](value.as_c_string_span().ptr())
        assert_queued_text(True,value,0,1 if selected else 0)
    app.drain()
    app.render()
    if action == MARKED_CANCEL:
        assert_true(equal_snapshots(before_finish_left,snapshot(app.left.view.doc)))
        assert_true(equal_snapshots(before_finish_right,snapshot(app.right.view.doc)))
    else:
        var local = String("🚀🚀🚀") if emoji else String("aaa")
        if owner == LEFT:
            assert_equal(app.left.view.field.text,local)
        else:
            assert_equal(app.right.view.field.text,local)
    pointer(app,LEFT,CONNECTION)
    var restored = String("🚀X🚀") if emoji else String("aXa")
    var expected = restored if action == MARKED_CANCEL else (String("🚀🚀X🚀") if emoji else String("aaXa"))
    if action != MARKED_CANCEL and selected and swapped:
        # Replacing the first item as the right author orders peer X before the new span.
        expected = String("X🚀🚀🚀") if emoji else String("Xaaa")
    assert_equal(app.left.view.field.text,expected)
    assert_equal(app.right.view.field.text,expected)
    assert_true(equal_snapshots(snapshot(app.left.view.doc),snapshot(app.right.view.doc)))
    if action != MARKED_CANCEL:
        pointer(app,owner,UNDO)
        assert_equal(app.left.view.field.text,restored)
        assert_equal(app.right.view.field.text,restored)
        pointer(app,owner,REDO)
        assert_equal(app.left.view.field.text,expected)
        assert_equal(app.right.view.field.text,expected)
    app.left.close(app.requests)
    app.right.close(app.requests)


@no_inline
def cancel_partial_mark() raises:
    var app = FormulaApp()
    pointer(app, LEFT, EDITOR)
    pointer(app, RIGHT, EDITOR)
    select(app.left, 1, 2)
    var draft = String("ab")
    external_call["moxi_formula_mark_text", NoneType](draft.as_c_string_span().ptr())
    select(app.right, 0, 0)
    type_native(app, RIGHT, "P")
    assert_true(app.reconcile_pending)
    assert_equal(snapshot_status(app.left, EDITOR, SUM), SELECTION_MARKED)
    external_call["moxi_formula_narrow_mark", NoneType]()
    app.drain()
    app.render()
    assert_equal(app.left.view.field.text, SUM)
    assert_equal(app.right.view.field.text, "Psum")
    assert_equal(snapshot_status(app.left, EDITOR, SUM), SELECTION_MARKED)
    external_call["moxi_formula_finish_marked", NoneType](Int32(0))
    app.drain()
    app.render()
    assert_false(app.reconcile_pending)
    assert_equal(snapshot_status(app.left, EDITOR, "Psum"), SELECTION_COMMITTED)
    assert_equal(app.left.view.field.text, "Psum")
    assert_equal(app.right.view.field.text, "Psum")
    assert_false(can_undo(app.left.view.doc))
    pointer(app, RIGHT, UNDO)
    assert_equal(app.left.view.field.text, SUM)
    assert_equal(app.right.view.field.text, SUM)
    app.left.close(app.requests)
    app.right.close(app.requests)



# Values match MOXI_PARTIAL_* in the native callback fixture.
comptime PARTIAL_UNDO = 0
comptime PARTIAL_REDO = 1
comptime PARTIAL_REFRESH_CANCEL = 2
comptime PARTIAL_REFRESH_UNMARK = 3
comptime PARTIAL_REFRESH_INSERT = 4

@no_inline
def partial_mark_recovery(actor: Int, action: Int) raises:
    var app = FormulaApp()
    var peer = RIGHT if actor == LEFT else LEFT
    pointer(app, LEFT, EDITOR)
    pointer(app, RIGHT, EDITOR)
    if actor == LEFT:
        app.left.window.activate()
    else:
        app.right.window.activate()
    if action <= PARTIAL_REDO:
        external_call["moxi_formula_seed_partial_history", NoneType](Int32(action == PARTIAL_REDO))
        app.drain()
        app.render()
    stop_capturing(app.left.view.doc)
    stop_capturing(app.right.view.doc)
    if actor == LEFT:
        select(app.left, 1, 2)
    else:
        select(app.right, 1, 2)
    var draft = String("ab")
    external_call["moxi_formula_mark_text", NoneType](draft.as_c_string_span().ptr())
    if peer == LEFT:
        select(app.left, 0, 0)
    else:
        select(app.right, 0, 0)
    type_native(app, peer, "P")
    assert_true(app.reconcile_pending)
    if actor == LEFT:
        assert_equal(snapshot_status(app.left, EDITOR, SUM), SELECTION_MARKED)
    else:
        assert_equal(snapshot_status(app.right, EDITOR, SUM), SELECTION_MARKED)
    external_call["moxi_formula_narrow_mark", NoneType]()
    var before_left = snapshot(app.left.view.doc)
    var before_right = snapshot(app.right.view.doc)
    assert_equal(external_call["moxi_formula_finish_partial", Int32](Int32(action)), 1)
    var cancel = action == PARTIAL_REFRESH_CANCEL
    var local = String("sumQ") if action <= PARTIAL_REDO else String("saYm")
    if not cancel:
        # History and a cancellation-only draft both retain full-value fallback.
        assert_queued_text(False, local, 0, 3)
    assert_true(equal_snapshots(before_left, snapshot(app.left.view.doc)))
    assert_true(equal_snapshots(before_right, snapshot(app.right.view.doc)))
    app.drain()
    app.render()
    assert_false(app.reconcile_pending)
    var expected = String("Psum") if cancel else String("P", local)
    assert_equal(app.left.view.field.text, expected)
    assert_equal(app.right.view.field.text, expected)
    assert_true(equal_snapshots(snapshot(app.left.view.doc), snapshot(app.right.view.doc)))
    if cancel:
        if actor == LEFT:
            assert_false(can_undo(app.left.view.doc))
        else:
            assert_false(can_undo(app.right.view.doc))
    else:
        pointer(app, actor, UNDO)
        if actor == LEFT:
            assert_true(can_redo(app.left.view.doc))
        else:
            assert_true(can_redo(app.right.view.doc))
        assert_equal(app.left.view.field.text, "Psum")
        assert_equal(app.right.view.field.text, "Psum")
        pointer(app, actor, REDO)
        assert_equal(app.left.view.field.text, expected)
        assert_equal(app.right.view.field.text, expected)
        pointer(app, actor, UNDO)
    # A cancelled/replayed mark must not poison the next ordinary exact edit.
    pointer(app, actor, EDITOR)
    if actor == LEFT:
        select(app.left, 4, 4)
    else:
        select(app.right, 4, 4)
    stop_capturing(app.left.view.doc)
    stop_capturing(app.right.view.doc)
    draft = "!"
    external_call["moxi_formula_insert", NoneType](draft.as_c_string_span().ptr())
    if action <= PARTIAL_REFRESH_CANCEL:
        assert_queued_text(True, "!", 4, 4)
    else:
        assert_queued_text(False, "Psum!", 0, 4)
    app.drain()
    app.render()
    assert_equal(app.left.view.field.text, "Psum!")
    assert_equal(app.right.view.field.text, "Psum!")
    pointer(app, actor, UNDO)
    assert_equal(app.left.view.field.text, "Psum")
    assert_equal(app.right.view.field.text, "Psum")
    pointer(app, actor, REDO)
    assert_equal(app.left.view.field.text, "Psum!")
    assert_equal(app.right.view.field.text, "Psum!")
    pointer(app, actor, UNDO)
    pointer(app, peer, UNDO)
    assert_equal(app.left.view.field.text, SUM)
    assert_equal(app.right.view.field.text, SUM)
    pointer(app, peer, REDO)
    assert_equal(app.left.view.field.text, "Psum")
    assert_equal(app.right.view.field.text, "Psum")
    print("PASS partial recovery", actor, action)
    app.left.close(app.requests)
    app.right.close(app.requests)


def main() raises:
    assert_true(len(argv()) == 2 or len(argv()) == 3)
    external_call["moxi_formula_begin_guard", NoneType]()
    var app = FormulaApp()
    external_call["moxi_formula_check_geometry", NoneType]()
    if len(argv()) == 3:
        assert_equal(argv()[2], "--selection-probe")
        selection_probe(app)
    else:
        replay(app, argv()[1])
        exact_editor_opt_in_guards()
        endpoint_replacement()
        same_text_edit_is_noop()
        full_then_two_precise_edits()
        mismatched_native_base_falls_back()
        for emoji in range(2):
            for swapped in range(2):
                for reverse in range(2):
                    selected_whole_edit_regression(Bool(emoji),Bool(swapped),Bool(reverse))
                    for command in range(3):
                        prefix_delete_regression(Bool(emoji),command,Bool(swapped),Bool(reverse))
            for operation in range(4):
                for swapped in range(2):
                    for reverse in range(2):
                        duplicate_edit_regression(Bool(emoji),operation,Bool(swapped),Bool(reverse))
            canvas_duplicate_delete(False,Bool(emoji))
            canvas_duplicate_delete(True,Bool(emoji))
        for emoji in range(2):
            for selected in range(2):
                for action in range(3):
                    for swapped in range(2):
                        marked_repeated_edit_regression(Bool(emoji),Bool(selected),action,Bool(swapped))
        queued_connected(False, False)
        queued_connected(True, False)
        queued_connected(False, True)
        queued_connected(True, True)
        queued_peer_close()
        queued_disconnect()
        queued_undo()
        cancelled_press()
        selection_case(False, False, False)
        selection_case(True, False, False)
        selection_case(False, True, True)
        selection_guards()
        cancel_partial_mark()
        for actor in [LEFT, RIGHT]:
            for action in range(5):
                partial_mark_recovery(actor, action)
        marked_peer_update(False)
        marked_peer_update(True)
        marked_numeric_peer_update(False)
        marked_numeric_peer_update(True)
        marked_numeric_peer_update(False, True)
        marked_numeric_peer_update(False, False, True)
        marked_numeric_peer_update(True, False, True)
        invalid_same_formula_reconnect()
        print("PASS numeric marked peer update: cancel, commit, close/reopen; invalid reconnect before advance")
        print("PASS native selection: caret, selected span, non-BMP prefix mapping, blur, wrong key/text, marked cancel/commit")
        print("PASS repaired batching, independent offline results, idle frames, hostile numeric drafts, separate undo groups, peer close")
    external_call["moxi_formula_assert_hidden", NoneType]()
