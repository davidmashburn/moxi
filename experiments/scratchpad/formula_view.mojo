"""Two offscreen AppKit owners driving the shared formula replay."""

from std.ffi import external_call
from std.os import mkdir
from std.sys import argv
from std.testing import assert_equal, assert_false, assert_true
from moxi.event import (
    Event, NONE_KIND, WINDOW_RESIZED_KIND, TEXT_INPUT_KIND, KEY_DOWN_KIND,
    KEY_LEFT, KEY_RIGHT, KEY_TAB, KEY_Z, MOD_SHIFT, MOD_COMMAND,
)
from moxi.native_instance import MacOSWindowInstance
from moxi.tasks import RequestScheduler, TASK_CANCELLED
from moxi.window import WindowConfig
from ymo.doc import Doc, can_undo, can_redo, equal_snapshots, snapshot, stop_capturing
from formula import (
    Data, View, exchange, LEFT, RIGHT, EDITOR, RUN,
    SUM, MEAN, SUM_SQUARES, MEAN_SQUARES, PENDING,
)


def capture_path(name: String) -> String:
    return String(argv()[1], "/", name, ".png")


def same_capture(a: String, b: String) raises -> Bool:
    # Compare only within one run, with the same scale, fonts and appearance.
    with open(capture_path(a), "r") as first:
        with open(capture_path(b), "r") as second:
            return first.read_bytes() == second.read_bytes()


struct Pane:
    var owner: Int
    var window: MacOSWindowInstance
    var view: View

    def __init__(out self, owner: Int, var doc: Doc, mut requests: RequestScheduler) raises:
        self.owner = owner
        self.window = MacOSWindowInstance()
        self.view = View(doc^, requests.mount_scope(owner))
        self.open()

    def open(mut self) raises:
        self.window.open(WindowConfig(String("Formula ", self.owner), 340, 140), 0, 0)
        assert_true(self.window.is_open())
        self.render()

    def close(mut self, mut requests: RequestScheduler) raises:
        assert_true(requests.unmount_scope(self.owner))
        self.window.activate()
        assert_equal(external_call["moxi_window_event_dropped_count", Int32](), 0)
        assert_equal(external_call["moxi_window_command_overflow_count", Int32](), 0)
        self.window.close()
        assert_false(self.window.is_open())

    @no_inline
    def render(mut self) raises:
        self.view.layout()
        # ColumnRuntime includes a surface clear. It belongs to the column
        # renderer, outside the retained frame's ordered widget slots.
        self.window.activate()
        var paint = self.view.runtime.paint()
        self.window.renderer.paint.begin_frame()
        for command in paint.commands:
            self.window.renderer.paint.draw(command)
        self.window.transport.publish_accessibility(self.view.runtime.accessibility())
        self.window.transport.present()
        assert_equal(external_call["moxi_window_command_overflow_count", Int32](), 0)

    def next_event(mut self) raises -> Event:
        for _ in range(8):
            var event = self.window.poll_event()
            if event.kind != WINDOW_RESIZED_KIND:
                return event^
        raise Error("Unexpected resize loop")

    # One callback must produce exactly one edit in the selected owner's queue.
    @no_inline
    def edit(mut self, value: String, *, replace_all: Bool = False) raises:
        self.window.activate()
        var text = value
        if replace_all:
            external_call["moxi_replay_replace_field_text", NoneType](text.as_c_string_span().ptr())
        else:
            external_call["moxi_replay_insert_text", NoneType](text.as_c_string_span().ptr())
        var event = self.next_event()
        assert_equal(event.kind, TEXT_INPUT_KIND)
        assert_true(event.target == -1 or event.target == EDITOR)
        assert_equal(event.text, value)
        if replace_all:
            # The field delegate reports the whole previous range. Canvas
            # insertText instead uses the current Moxi caret/selection.
            assert_equal(event.replacement_start, 0)
            assert_equal(event.replacement_end, self.view.field.text.count_codepoints())
            assert_true(self.view.field.select_all())
        else:
            assert_equal(event.replacement_start, -1)
            assert_equal(event.replacement_end, -1)
        assert_true(self.view.type_text(event.text))
        assert_equal(self.next_event().kind, NONE_KIND)
        self.render()

    @no_inline
    def key(mut self, data: Data, key: Int, modifiers: Int = 0) raises:
        self.window.activate()
        external_call["moxi_replay_key", NoneType](Int32(key), Int32(modifiers))
        var event = self.next_event()
        assert_equal(event.kind, KEY_DOWN_KIND)
        assert_equal(event.key, key)
        assert_equal(event.modifiers, modifiers)
        if event.key == KEY_TAB:
            assert_true(self.view.runtime.move_focus((event.modifiers & MOD_SHIFT) != 0))
        elif event.key == KEY_Z and (event.modifiers & MOD_COMMAND) != 0:
            # Send document history commands to the canvas, outside the
            # field editor's private AppKit undo manager.
            assert_equal(self.view.runtime.focus_id(), RUN)
            assert_true(self.view.history(data, forward=(event.modifiers & MOD_SHIFT) != 0))
        else:
            assert_equal(self.view.runtime.focus_id(), EDITOR)
            assert_true(self.view.field.handle_key(event.key, event.modifiers))
            # Canvas navigation changes only the range. Hand focus back to
            # the canvas so AppKit takes that range on the next projection.
            external_call["moxi_window_focus_canvas", NoneType]()
        assert_equal(self.next_event().kind, NONE_KIND)
        self.render()

    def select_square(mut self, data: Data) raises:
        for _ in range(6):
            self.key(data, KEY_LEFT, MOD_SHIFT)
        assert_equal(self.view.field.selected_text(), "square")

    @no_inline
    def capture(
        mut self, name: String, phrase: String, output: String, focus: Int,
        *, repaint: Bool = True,
    ) raises:
        self.view.check_frame(phrase, output)
        assert_equal(self.view.runtime.focus_id(), focus)
        if repaint:
            self.render()
        self.window.activate()
        var text = phrase
        var label = output
        assert_true(external_call["moxi_replay_input_ink", Int32](text.as_c_string_span().ptr()) > 0)
        assert_equal(external_call["moxi_replay_label_fits", Int32](label.as_c_string_span().ptr()), 1)
        var file = capture_path(name)
        assert_equal(external_call["moxi_replay_capture", Int32](file.as_c_string_span().ptr()), 1)
        print(name, "window", self.window.handle, "scope", self.view.scope.id,
              "focus", focus, "anchor", self.view.field.anchor, "cursor", self.view.field.cursor,
              "text", phrase, "output", output)


@no_inline
def history(mut left: Pane, mut right: Pane, data: Data) raises:
    right.key(data, KEY_TAB)
    left.key(data, KEY_Z, MOD_COMMAND)
    assert_false(can_undo(left.view.doc))
    exchange(left.view, right.view, data)
    left.capture("undo-left", SUM_SQUARES, PENDING, RUN)
    right.key(data, KEY_Z, MOD_COMMAND)
    assert_false(can_undo(right.view.doc))
    exchange(left.view, right.view, data)
    right.capture("undo-right", SUM, PENDING, RUN)
    left.key(data, KEY_Z, MOD_COMMAND | MOD_SHIFT)
    right.key(data, KEY_Z, MOD_COMMAND | MOD_SHIFT)
    assert_false(can_redo(left.view.doc))
    assert_false(can_redo(right.view.doc))
    exchange(left.view, right.view, data)
    right.key(data, KEY_TAB)
    right.capture("redo-right", MEAN_SQUARES, PENDING, EDITOR)


@no_inline
def concurrent_insert() raises:
    var data = Data()
    var requests = RequestScheduler()
    var seed = Doc(LEFT, "formula")
    seed.insert(0, "square")
    var peer = Doc(RIGHT, "formula")
    peer.apply_update(seed.encode_update())
    var left = Pane(LEFT, seed^, requests)
    var right = Pane(RIGHT, peer^, requests)
    # Alternate owners even though both fields have the same control ID.
    for _ in range(6):
        left.key(data, KEY_LEFT)
        right.key(data, KEY_LEFT)
    var base = left.view.doc.encode_state_vector()
    left.edit("me")
    var first = left.view.doc.encode_diff(base)
    var middle = left.view.doc.encode_state_vector()
    left.edit("an")
    var tail = left.view.doc.encode_diff(middle)
    stop_capturing(left.view.doc)
    right.edit(" of ")
    stop_capturing(right.view.doc)
    for _ in range(6):
        right.key(data, KEY_RIGHT)
    right.select_square(data)
    var before = snapshot(right.view.doc)
    for _ in range(2):
        assert_true(right.view.receive(left.view, tail, data))
    assert_true(equal_snapshots(before, snapshot(right.view.doc)))
    assert_equal(right.view.field.anchor, 10)
    assert_equal(right.view.field.cursor, 4)
    right.capture("gap-right", " of square", PENDING, EDITOR)
    left.capture("gap-left", "meansquare", PENDING, EDITOR)
    assert_true(right.view.receive(left.view, first, data))
    assert_equal(right.view.field.text, MEAN_SQUARES)
    exchange(left.view, right.view, data)
    assert_equal(left.view.field.cursor, 4)
    var job = right.view.submit(requests, data)
    var result = job.finish(requests)
    assert_true(right.view.deliver(requests, data, job, result))
    assert_true(right.view.receive(left.view, first, data))
    assert_true(right.view.receive(left.view, tail, data))
    assert_equal(right.view.field.anchor, 14)
    assert_equal(right.view.field.cursor, 8)
    right.capture("caught-up-right", MEAN_SQUARES, String(Float64(11)), EDITOR)
    left.key(data, KEY_TAB)
    left.key(data, KEY_Z, MOD_COMMAND)
    assert_false(can_undo(left.view.doc))
    exchange(left.view, right.view, data)
    right.capture("deletion-right", " of square", PENDING, EDITOR)
    assert_equal(right.view.field.anchor, 10)
    assert_equal(right.view.field.cursor, 4)
    left.close(requests)
    right.close(requests)


@no_inline
def unicode_replacement() raises:
    var data = Data()
    var requests = RequestScheduler()
    var seed = Doc(LEFT, "formula")
    seed.insert(0, "a😀b")
    var peer = Doc(RIGHT, "formula")
    peer.apply_update(seed.encode_update())
    var left = Pane(LEFT, seed^, requests)
    var right = Pane(RIGHT, peer^, requests)
    left.key(data, KEY_LEFT, MOD_SHIFT)
    assert_equal(left.view.field.selected_text(), "b")
    left.edit("𝑥")
    exchange(left.view, right.view, data)
    # The peer's caret stays before the replacement of its deleted neighbor.
    assert_equal(right.view.field.cursor, 2)
    right.capture("unicode-peer", "a😀𝑥", PENDING, EDITOR)
    right.key(data, KEY_RIGHT)
    right.key(data, KEY_LEFT, MOD_SHIFT)
    assert_equal(right.view.field.selected_text(), "𝑥")
    right.edit("c")
    exchange(left.view, right.view, data)
    left.capture("unicode-return", "a😀c", PENDING, EDITOR)
    left.close(requests)
    right.close(requests)


def main() raises:
    assert_equal(len(argv()), 2)
    mkdir(argv()[1])
    unicode_replacement()
    concurrent_insert()
    var data = Data()
    var requests = RequestScheduler()
    var seed = Doc(LEFT, "formula")
    seed.insert(0, SUM)
    var peer = Doc(RIGHT, "formula")
    peer.apply_update(seed.encode_update())
    var left = Pane(LEFT, seed^, requests)
    var right = Pane(RIGHT, peer^, requests)
    assert_true(left.window.handle != right.window.handle)
    var slow = left.view.submit(requests, data)
    left.edit(MEAN, replace_all=True)
    stop_capturing(left.view.doc)
    right.edit(" of ")
    right.edit("square")
    stop_capturing(right.view.doc)
    var old = right.view.submit(requests, data)
    var held = old.finish(requests)
    assert_true(right.view.deliver(requests, data, old, held))
    right.capture("unselected-right", SUM_SQUARES, String(Float64(55)), EDITOR)
    right.select_square(data)
    left.capture("before-left", MEAN, PENDING, EDITOR)
    right.capture("before-right", SUM_SQUARES, String(Float64(55)), EDITOR)
    assert_false(same_capture("unselected-right", "before-right"))
    assert_equal(right.view.field.anchor, 13)
    assert_equal(right.view.field.cursor, 7)

    exchange(left.view, right.view, data)
    assert_true(requests.should_deliver(held))
    assert_false(right.view.deliver(requests, data, old, held))
    right.capture("merged-right", MEAN_SQUARES, PENDING, EDITOR)
    assert_true(requests.cancel(slow.handle))
    var cancelled = requests.pop_ready()
    assert_true(cancelled.matches(slow.handle))
    assert_equal(cancelled.status, TASK_CANCELLED)
    assert_false(left.view.deliver(requests, data, slow, cancelled))
    var prior = right.view.submit(requests, data)
    var outdated = prior.finish(requests)
    assert_true(right.view.deliver(requests, data, prior, outdated))
    right.capture("version-one", MEAN_SQUARES, String(Float64(11)), EDITOR)
    data.replace(2, 7)
    exchange(left.view, right.view, data)
    assert_true(requests.should_deliver(outdated))
    assert_false(right.view.deliver(requests, data, prior, outdated))
    right.capture("version-two", MEAN_SQUARES, PENDING, EDITOR)

    var a = left.view.submit(requests, data)
    var b = right.view.submit(requests, data)
    left.key(data, KEY_TAB)
    var latest = b.finish(requests)
    assert_false(left.view.deliver(requests, data, b, latest))
    assert_true(right.view.deliver(requests, data, b, latest))
    var current = a.finish(requests)
    assert_true(left.view.deliver(requests, data, a, current))
    var result = String(Float64(19))
    left.capture("current-left", MEAN_SQUARES, result, RUN)
    right.capture("current-right", MEAN_SQUARES, result, EDITOR)
    assert_equal(slow.evaluate(), 15.0)
    assert_false(requests.complete(slow.handle, payload=String(slow.evaluate())))
    assert_false(right.view.deliver(requests, data, prior, outdated))
    assert_false(right.view.deliver(requests, data, old, held))
    exchange(left.view, right.view, data)
    assert_equal(left.view.field.cursor, 4)
    assert_equal(right.view.field.anchor, 14)
    assert_equal(right.view.field.cursor, 8)
    assert_equal(right.view.field.selected_text(), "square")
    left.capture("late-left", MEAN_SQUARES, result, RUN)
    right.capture("late-right", MEAN_SQUARES, result, EDITOR)

    assert_true(same_capture("current-left", "late-left"))
    assert_true(same_capture("current-right", "late-right"))

    # Reuse the logical owner and unchanged inputs, but retire both identities.
    var retired = left.window.handle
    var scope = left.view.scope
    var pending = left.view.submit(requests, data)
    left.window.activate()
    external_call["moxi_replay_key", NoneType](Int32(KEY_TAB), Int32(0))
    left.close(requests)
    var closed = requests.pop_ready()
    assert_true(closed.matches(pending.handle))
    assert_equal(closed.status, TASK_CANCELLED)
    assert_false(requests.should_deliver(closed))
    assert_false(requests.scope_is_active(scope))
    assert_true(requests.should_deliver(latest))
    assert_equal(requests.mounted_scope_count(), 1)
    assert_equal(right.next_event().kind, NONE_KIND)
    left.view.scope = requests.mount_scope(LEFT)
    left.open()
    assert_true(left.window.handle != retired)
    assert_equal(external_call["moxi_window_select_instance", Int32](retired), 0)
    assert_true(left.view.scope.id != scope.id)
    assert_equal(left.next_event().kind, NONE_KIND)
    assert_false(requests.should_deliver(current))
    assert_false(requests.complete(pending.handle, payload=result))
    assert_false(left.view.deliver(requests, data, a, current))
    left.capture("reopened-left", MEAN_SQUARES, PENDING, RUN)
    var fresh = left.view.submit(requests, data)
    var restored = fresh.finish(requests)
    assert_true(left.view.deliver(requests, data, fresh, restored))
    left.capture("restored-left", MEAN_SQUARES, result, RUN)
    # Inspect the sibling's existing native pixels before any resubmission.
    right.capture("survivor-right", MEAN_SQUARES, result, EDITOR, repaint=False)
    assert_true(same_capture("current-left", "restored-left"))
    assert_true(same_capture("current-right", "survivor-right"))
    history(left, right, data)
    var final_left = left.view.submit(requests, data)
    var final_right = right.view.submit(requests, data)
    var l = final_left.finish(requests)
    var r = final_right.finish(requests)
    assert_true(left.view.deliver(requests, data, final_left, l))
    assert_true(right.view.deliver(requests, data, final_right, r))
    left.capture("final-left", MEAN_SQUARES, result, RUN)
    right.capture("final-right", MEAN_SQUARES, result, EDITOR)
    left.close(requests)
    right.close(requests)
    assert_equal(requests.mounted_scope_count(), 0)
    assert_equal(requests.pending_count(), 0)
    assert_equal(requests.ready_count(), 0)
    print("PASS native formula replay")
