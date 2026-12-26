"""Headless replay of two people editing one formula over a local dataset."""

from std.testing import assert_equal, assert_true, assert_false
from mojj.strings import Expr
from moxi.column_runtime import ColumnRuntime
from moxi.column_view import ColumnView
from moxi.controls_text import TextInputControl, TextInputState
from moxi.geometry import Rect
from moxi.tasks import (
    RequestHandle, RequestResult, RequestScheduler, RequestScopeHandle,
    TASK_CANCELLED, TASK_COMPLETED,
)
from moxi.text_boundary import clamp_text_boundary
from ymo.binary import bytes_equal
from ymo.doc import (
    Doc, Edit, RelativePosition, absolute_index, delete_edit, insert_edit,
    can_redo, can_undo, equal_snapshots, snapshot,
    manager, redo, relative_from_index, stop_capturing, transact, undo,
)
from ymo.simulated import reconcile
from ymo.utf16 import utf16_length

comptime EDITOR = 1
comptime OUTPUT = 2
comptime RUN = 3
comptime EVALUATE = 1
comptime LEFT = 1
comptime RIGHT = 2
comptime SUM = "sum"
comptime MEAN = "mean"
comptime SUM_SQUARES = "sum of square"
comptime MEAN_SQUARES = "mean of square"
comptime PENDING = "Pending"


struct Data:
    var version: Int
    var values: List[Float64]

    def __init__(out self):
        self.version = 1
        self.values = [1.0, 2.0, 3.0, 4.0, 5.0]

    def replace(mut self, index: Int, value: Float64):
        self.values[index] = value
        self.version += 1


struct Job:
    """The fake worker owns an immutable snapshot taken at submission."""

    var handle: RequestHandle
    var phrase: String
    var version: Int
    var values: List[Float64]

    def __init__(out self, handle: RequestHandle, phrase: String, data: Data):
        self.handle = handle
        self.phrase = phrase
        self.version = data.version
        self.values = data.values.copy()

    def evaluate(self) raises -> Float64:
        if self.phrase == SUM:
            return Expr[SUM].reduce(self.values)
        if self.phrase == MEAN:
            return Expr[MEAN].reduce(self.values)
        if self.phrase == SUM_SQUARES:
            return Expr[SUM_SQUARES].reduce(self.values)
        if self.phrase == MEAN_SQUARES:
            return Expr[MEAN_SQUARES].reduce(self.values)
        raise Error("unsupported formula")

    def finish(self, mut requests: RequestScheduler) raises -> RequestResult:
        assert_true(requests.complete(self.handle, payload=String(self.evaluate())))
        var result = requests.pop_ready()
        assert_true(result.matches(self.handle))
        return result


def _document_offset(text: String, index: Int) -> Int:
    # Moxi indexes code points. Ymo indexes UTF-16 code units.
    return utf16_length(String(text[codepoint=0:index]))


def _field_offset(text: String, offset: Int) raises -> Int:
    var units = 0
    var index = 0
    for point in text.codepoints():
        if units == offset:
            break
        units += 2 if Int(point) > 0xFFFF else 1
        index += 1
    if units != offset:
        raise Error("Formula position is not a UTF-16 character boundary")
    return clamp_text_boundary(text, index)


struct Selection:
    var anchor: RelativePosition
    var cursor: RelativePosition

    def __init__(out self, doc: Doc, field: TextInputState) raises:
        # Keep both ends inside the selected range, regardless of direction.
        # A caret stays after the preceding character on a concurrent insert.
        var anchor = field.anchor if field.has_selection() else field.cursor
        var backward = anchor > field.cursor
        self.anchor = relative_from_index(
            doc, _document_offset(field.text, anchor), -1 if backward else 0
        )
        self.cursor = relative_from_index(
            doc, _document_offset(field.text, field.cursor), 0 if backward else -1
        )


struct View:
    var doc: Doc
    var field: TextInputState
    var runtime: ColumnRuntime
    var scope: RequestScopeHandle
    var output: String
    var output_version: Int
    var can_write: Bool

    def __init__(out self, var doc: Doc, scope: RequestScopeHandle) raises:
        manager(doc)
        # Replay groups end explicitly, independent of host load.
        doc.undo.use_manual_clock = True
        doc.undo.manual_time_ms = 1
        self.can_write = True
        self.field = TextInputState(doc.to_string())
        self.doc = doc^
        self.scope = scope
        self.runtime = ColumnRuntime()
        self.output = PENDING
        self.output_version = 0
        self.layout()

    @no_inline
    def layout(mut self):
        var tree = ColumnView(Rect(0, 0, 340, 140), 8, 6)
        tree.add(TextInputControl(
            EDITOR, self.field.text, self.field.cursor, self.field.anchor, 32,
        ).node())
        tree.add_label(OUTPUT, self.output, 28)
        tree.add_button(RUN, "Evaluate", 32)
        tree.layout()
        self.runtime.reconcile(tree)

    @no_inline
    def check_frame(mut self, text: String, output: String) raises:
        self.layout()
        var frame = self.runtime.paint()
        var editor = frame.command(1)
        assert_equal(editor.id, EDITOR)
        assert_equal(editor.text, text)
        assert_equal(editor.text, self.doc.to_string())
        assert_equal(editor.cursor, self.field.cursor)
        assert_equal(editor.selection_start, self.field.selection_start())
        assert_equal(editor.selection_end, self.field.selection_end())
        assert_equal(editor.focused, self.runtime.focus_id() == EDITOR)
        assert_equal(frame.command(2).id, OUTPUT)
        assert_equal(frame.command(2).text, output)

    @no_inline
    def type_text(mut self, input: String) raises -> Bool:
        if not self.can_write:
            return False
        assert_equal(self.runtime.focus_id(), EDITOR)
        var start = _document_offset(self.field.text, self.field.selection_start())
        var count = _document_offset(self.field.text, self.field.selection_end()) - start
        if not self.field.replace_text_range(
            input, self.field.selection_start(), self.field.selection_end()
        ):
            return False
        # Insertions and deletions can join clusters across the edit.
        self.field.cursor = clamp_text_boundary(self.field.text, self.field.cursor)
        var edits = List[Edit]()
        if count > 0:
            edits.append(delete_edit(start, count))
        if input:
            edits.append(insert_edit(start, input))
        _ = transact(self.doc, edits)
        assert_equal(self.doc.to_string(), self.field.text)
        self.output = PENDING
        return True

    def receive(mut self, sender: View, update: List[UInt8], data: Data) raises -> Bool:
        # The local fixture supplies the sender independently of the bytes.
        if not sender.can_write:
            return False
        var selection = Selection(self.doc, self.field)
        self.doc.apply_update(update)
        self.refresh(selection, data.version)
        return True

    def history(mut self, data: Data, *, forward: Bool) raises -> Bool:
        if not self.can_write:
            return False
        if not (can_redo(self.doc) if forward else can_undo(self.doc)):
            return False
        var selection = Selection(self.doc, self.field)
        if forward:
            redo(self.doc)
        else:
            undo(self.doc)
        self.refresh(selection, data.version)
        return True

    def refresh(mut self, selection: Selection, version: Int) raises:
        var selected = self.field.has_selection()
        var phrase = self.doc.to_string()
        if self.field.text != phrase or self.output_version != version:
            self.output = PENDING
        # Relative positions can move even when visible text is unchanged.
        var cursor = _field_offset(phrase, absolute_index(self.doc, selection.cursor))
        var anchor = -1
        if selected:
            anchor = _field_offset(phrase, absolute_index(self.doc, selection.anchor))
        self.field.set_text(phrase)
        self.field.cursor = cursor
        self.field.anchor = anchor

    def submit(mut self, mut requests: RequestScheduler, data: Data) -> Job:
        self.output = PENDING
        var handle = requests.request_in_scope(self.scope, EVALUATE, "formula", 60)
        return Job(handle, self.field.text, data)

    def deliver(
        mut self, requests: RequestScheduler, data: Data, job: Job, result: RequestResult,
    ) -> Bool:
        if (
            result.status != TASK_COMPLETED or result.scope_id != self.scope.id
            or not result.matches(job.handle)
            or not requests.should_deliver(result)
            or job.version != data.version or job.phrase != self.field.text
        ):
            return False
        self.output = result.payload
        self.output_version = job.version
        return True


@no_inline
def exchange(mut left: View, mut right: View, data: Data) raises:
    # This bidirectional reconnect is for two authors. A viewer only receives.
    assert_true(left.can_write and right.can_write)
    var a = Selection(left.doc, left.field)
    var b = Selection(right.doc, right.field)
    reconcile(left.doc, right.doc)
    left.refresh(a, data.version)
    right.refresh(b, data.version)
    assert_true(equal_snapshots(snapshot(left.doc), snapshot(right.doc)))
    assert_equal(left.field.text, right.field.text)


@no_inline
def check_history(mut left: Doc, mut right: Doc) raises:
    # The seed predates both undo managers. Neither remote updates nor the
    # other author's undo should take a slot in local history.
    undo(left)
    assert_equal(left.to_string(), SUM_SQUARES)
    undo(left)
    assert_equal(left.to_string(), SUM_SQUARES)
    reconcile(left, right)
    assert_equal(right.to_string(), SUM_SQUARES)
    undo(right)
    assert_equal(right.to_string(), SUM)
    undo(right)
    assert_equal(right.to_string(), SUM)
    reconcile(left, right)
    assert_equal(left.to_string(), SUM)
    redo(left)
    redo(right)
    reconcile(left, right)
    assert_equal(left.to_string(), MEAN_SQUARES)
    assert_equal(right.to_string(), MEAN_SQUARES)


@no_inline
def check_concurrent_insert() raises:
    var requests = RequestScheduler()
    var data = Data()
    var seed = Doc(LEFT, "formula")
    seed.insert(0, "square")
    var peer = Doc(RIGHT, "formula")
    peer.apply_update(seed.encode_update())
    var left = View(seed^, requests.mount_scope(LEFT))
    var right = View(peer^, requests.mount_scope(RIGHT))

    # Both authors insert at zero. LEFT sorts first at this shared boundary.
    left.field.cursor = 0
    right.field.cursor = 0
    var base = left.doc.encode_state_vector()
    assert_true(left.type_text("me"))
    var first = left.doc.encode_diff(base)
    var middle = left.doc.encode_state_vector()
    assert_true(left.type_text("an"))
    var last = left.doc.encode_diff(middle)
    stop_capturing(left.doc)
    assert_true(right.type_text(" of "))
    stop_capturing(right.doc)
    right.field.anchor = 10  # Select square backwards, cursor at 4.

    # The tail cannot integrate before its predecessor. The other direction
    # stays disconnected until the state-vector exchange.
    var before = snapshot(right.doc)
    assert_true(right.receive(left, last, data))
    assert_true(right.receive(left, last, data))
    assert_true(equal_snapshots(before, snapshot(right.doc)))
    right.check_frame(" of square", PENDING)
    assert_equal(right.field.anchor, 10)
    assert_equal(right.field.cursor, 4)
    assert_true(right.receive(left, first, data))
    right.check_frame(MEAN_SQUARES, PENDING)
    assert_equal(right.field.anchor, 14)
    assert_equal(right.field.cursor, 8)
    left.check_frame("meansquare", PENDING)
    exchange(left, right, data)
    assert_equal(left.field.cursor, 4)
    var job = right.submit(requests, data)
    var result = job.finish(requests)
    assert_true(right.deliver(requests, data, job, result))
    assert_true(right.receive(left, first, data))
    assert_true(right.receive(left, last, data))
    right.check_frame(MEAN_SQUARES, String(Float64(11)))
    assert_equal(right.field.selected_text(), "square")
    assert_equal(right.field.anchor, 14)
    assert_equal(right.field.cursor, 8)
    assert_true(equal_snapshots(snapshot(left.doc), snapshot(right.doc)))

    # Downgrade an author with real undo history. Even a valid new update
    # from that session must be refused before it reaches the other replica.
    right.can_write = False
    assert_true(can_undo(right.doc))
    assert_false(right.type_text("x"))
    assert_false(right.history(data, forward=False))
    var attempt = Doc(RIGHT, "formula")
    attempt.apply_update(right.doc.encode_update())
    attempt.insert(0, "x")
    var unauthorized = attempt.encode_diff(left.doc.encode_state_vector())
    var control = Doc(LEFT, "formula")
    control.apply_update(left.doc.encode_update())
    control.apply_update(unauthorized)
    assert_equal(control.to_string(), "xmean of square")
    assert_false(left.receive(right, unauthorized, data))
    left.check_frame(MEAN_SQUARES, PENDING)
    right.check_frame(MEAN_SQUARES, String(Float64(11)))
    assert_equal(right.field.anchor, 14)
    assert_equal(right.field.cursor, 8)
    assert_equal(right.runtime.focus_id(), EDITOR)
    assert_true(can_undo(right.doc))
    assert_false(can_redo(right.doc))
    assert_true(equal_snapshots(snapshot(left.doc), snapshot(right.doc)))

    # Undo both keystrokes together. A viewer can still receive the delete.
    assert_true(left.history(data, forward=False))
    assert_false(can_undo(left.doc))
    assert_true(bytes_equal(left.doc.encode_state_vector(), right.doc.encode_state_vector()))
    left.check_frame(" of square", PENDING)
    var deletion = left.doc.encode_diff(right.doc.encode_state_vector())
    assert_true(right.receive(left, deletion, data))
    assert_true(equal_snapshots(snapshot(left.doc), snapshot(right.doc)))
    right.check_frame(" of square", PENDING)
    assert_equal(right.field.anchor, 10)
    assert_equal(right.field.cursor, 4)
    right.can_write = True
    assert_true(left.history(data, forward=True))
    exchange(left, right, data)
    right.check_frame(MEAN_SQUARES, PENDING)
    assert_true(right.history(data, forward=False))
    assert_false(can_undo(right.doc))
    right.check_frame("meansquare", PENDING)
    assert_equal(right.field.anchor, 10)
    assert_equal(right.field.cursor, 4)
    assert_true(bytes_equal(left.doc.encode_state_vector(), right.doc.encode_state_vector()))
    exchange(left, right, data)
    left.check_frame("meansquare", PENDING)
    right.can_write = False
    assert_false(right.history(data, forward=True))
    assert_true(can_redo(right.doc))
    right.can_write = True
    assert_true(right.history(data, forward=True))
    exchange(left, right, data)
    left.check_frame(MEAN_SQUARES, PENDING)
    right.check_frame(MEAN_SQUARES, PENDING)
    assert_equal(right.field.anchor, 14)
    assert_equal(right.field.cursor, 8)
    assert_equal(right.field.selected_text(), "square")
    assert_false(can_redo(left.doc))
    assert_false(can_redo(right.doc))
    assert_true(requests.unmount_scope(LEFT))
    assert_true(requests.unmount_scope(RIGHT))
    print("Concurrent insert replay passed", right.field.anchor, right.field.cursor,
          right.field.selected_text())


@no_inline
def check_unicode_edits() raises:
    var requests = RequestScheduler()
    var data = Data()
    var seed = Doc(LEFT, "formula")
    seed.insert(0, "a😀b")
    var peer = Doc(RIGHT, "formula")
    peer.apply_update(seed.encode_update())
    var left = View(seed^, requests.mount_scope(LEFT))
    var right = View(peer^, requests.mount_scope(RIGHT))

    # Replace b after a two-unit character, then replace the emoji itself.
    left.field.anchor = 2
    assert_true(left.type_text("𝑥"))
    assert_equal(left.field.text, "a😀𝑥")
    stop_capturing(left.doc)
    exchange(left, right, data)
    assert_equal(left.field.cursor, 3)
    right.field.anchor = 3
    right.field.cursor = 2
    left.field.anchor = 1
    left.field.cursor = 2
    assert_true(left.type_text("é"))
    stop_capturing(left.doc)
    exchange(left, right, data)
    assert_equal(right.field.text, "aé𝑥")
    assert_equal(right.field.selected_text(), "𝑥")
    assert_equal(right.field.anchor, 4)
    assert_equal(right.field.cursor, 3)
    assert_true(left.history(data, forward=False))
    exchange(left, right, data)
    assert_equal(right.field.text, "a😀𝑥")
    assert_equal(right.field.selected_text(), "𝑥")
    assert_true(left.history(data, forward=True))
    exchange(left, right, data)
    assert_equal(right.field.text, "aé𝑥")
    assert_equal(right.field.selected_text(), "𝑥")
    # A forward selection follows two out-of-order inserts at the start.
    right.field.anchor = 3
    right.field.cursor = 4
    left.field.cursor = 0
    var base = left.doc.encode_state_vector()
    assert_true(left.type_text("😀"))
    var first = left.doc.encode_diff(base)
    var middle = left.doc.encode_state_vector()
    assert_true(left.type_text("b"))
    var last = left.doc.encode_diff(middle)
    assert_true(right.receive(left, last, data))
    assert_true(right.receive(left, last, data))
    assert_equal(right.field.text, "aé𝑥")
    assert_true(right.receive(left, first, data))
    assert_true(right.receive(left, first, data))
    assert_equal(right.field.text, "😀baé𝑥")
    assert_equal(right.field.anchor, 5)
    assert_equal(right.field.cursor, 6)
    assert_equal(right.field.selected_text(), "𝑥")
    assert_true(equal_snapshots(snapshot(left.doc), snapshot(right.doc)))
    assert_true(requests.unmount_scope(LEFT))
    assert_true(requests.unmount_scope(RIGHT))
    print("Unicode formula replay passed")


@no_inline
def check_unicode_selection(
    mut view: View, prefix: String, backward: Bool,
) raises:
    view.check_frame(prefix + "a🌍éb🌱cd", PENDING)
    var start = prefix.count_codepoints() + 4
    assert_equal(view.field.anchor, start + (3 if backward else 0))
    assert_equal(view.field.cursor, start + (0 if backward else 3))
    assert_equal(view.field.selected_text(), "b🌱c")


@no_inline
def check_unicode_history(backward: Bool) raises:
    var requests = RequestScheduler()
    var data = Data()
    var seed = Doc(LEFT, "formula")
    seed.insert(0, "a🌍éb🌱cd")
    var peer = Doc(RIGHT, "formula")
    peer.apply_update(seed.encode_update())
    var left = View(seed^, requests.mount_scope(LEFT))
    var right = View(peer^, requests.mount_scope(RIGHT))
    right.field.anchor = 7 if backward else 4
    right.field.cursor = 4 if backward else 7

    # The second insertion follows an astral scalar and a decomposed accent.
    left.field.cursor = 0
    var base = left.doc.encode_state_vector()
    assert_true(left.type_text("🧪é"))
    var first = left.doc.encode_diff(base)
    var middle = left.doc.encode_state_vector()
    assert_true(left.type_text("🚀"))
    var last = left.doc.encode_diff(middle)
    stop_capturing(left.doc)
    var prefix = String("🧪é🚀")
    assert_equal(left.field.cursor, 4)

    var before = snapshot(right.doc)
    for _ in range(2):
        assert_true(right.receive(left, last, data))
        assert_true(equal_snapshots(before, snapshot(right.doc)))
        check_unicode_selection(right, "", backward)
    assert_true(right.receive(left, first, data))
    check_unicode_selection(right, prefix, backward)
    var integrated = snapshot(right.doc)
    assert_true(right.receive(left, last, data))
    assert_true(equal_snapshots(integrated, snapshot(right.doc)))
    check_unicode_selection(right, prefix, backward)

    # The selected three codepoints occupy four UTF-16 units.
    assert_true(right.type_text("🌿"))
    stop_capturing(right.doc)
    exchange(left, right, data)
    right.check_frame(prefix + "a🌍é🌿d", PENDING)
    assert_equal(right.field.cursor, 9)
    assert_equal(right.field.anchor, -1)
    assert_true(left.history(data, forward=False))
    exchange(left, right, data)
    right.check_frame("a🌍é🌿d", PENDING)
    assert_equal(right.field.cursor, 5)
    assert_false(left.history(data, forward=False))
    assert_true(right.history(data, forward=False))
    exchange(left, right, data)
    right.check_frame("a🌍éb🌱cd", PENDING)
    assert_true(left.history(data, forward=True))
    exchange(left, right, data)
    left.check_frame(prefix + "a🌍éb🌱cd", PENDING)
    assert_true(right.history(data, forward=True))
    exchange(left, right, data)
    right.check_frame(prefix + "a🌍é🌿d", PENDING)


@no_inline
def check_joined_clusters() raises:
    var requests = RequestScheduler()
    var data = Data()
    var seed = Doc(LEFT, "formula")
    seed.insert(0, "🏽e")
    var peer = Doc(RIGHT, "formula")
    peer.apply_update(seed.encode_update())
    var left = View(seed^, requests.mount_scope(LEFT))
    var right = View(peer^, requests.mount_scope(RIGHT))

    # A local insertion joins the modifier. A remote accent then joins the
    # final e at the other view's caret. Moxi breaks boundary ties leftward.
    left.field.cursor = 0
    assert_true(left.type_text("👍"))
    assert_equal(left.field.cursor, 0)
    exchange(left, right, data)
    assert_equal(right.field.cursor, 3)
    left.field.cursor = 3
    assert_true(left.type_text("\u0301"))
    exchange(left, right, data)
    right.check_frame("👍🏽é", PENDING)
    assert_equal(right.field.cursor, 2)
    assert_equal(left.field.cursor, 4)


def main() raises:
    check_unicode_edits()
    for backward in [False, True]:
        check_unicode_history(backward)
    check_joined_clusters()
    print("Unicode selection, history and joined cluster replay passed")
    check_concurrent_insert()
    var data = Data()
    var requests = RequestScheduler()
    var seed = Doc(LEFT, "formula")
    seed.insert(0, SUM)
    var peer = Doc(RIGHT, "formula")
    peer.apply_update(seed.encode_update())
    var left = View(seed^, requests.mount_scope(LEFT))
    var right = View(peer^, requests.mount_scope(RIGHT))
    assert_equal(requests.mounted_scope_count(), 2)
    var slow = left.submit(requests, data)

    # Both authors edit the same seed offline while evaluation is pending.
    assert_true(left.field.select_all())
    assert_true(left.type_text(MEAN))
    stop_capturing(left.doc)
    assert_true(right.type_text(" of "))
    assert_true(right.type_text("square"))
    stop_capturing(right.doc)
    right.field.anchor = 7
    left.check_frame(MEAN, PENDING)
    right.check_frame(SUM_SQUARES, PENDING)
    var earlier = right.submit(requests, data)
    var held = earlier.finish(requests)
    assert_equal(held.payload, String(Float64(55)))
    assert_true(right.deliver(requests, data, earlier, held))
    right.check_frame(SUM_SQUARES, String(Float64(55)))
    exchange(left, right, data)
    right.check_frame(MEAN_SQUARES, PENDING)
    assert_equal(left.field.cursor, 4)
    assert_equal(right.field.anchor, 8)
    assert_equal(right.field.cursor, 14)
    assert_equal(right.field.selected_text(), "square")
    assert_true(requests.should_deliver(held))
    assert_false(right.deliver(requests, data, earlier, held))

    var old_data = right.submit(requests, data)
    var outdated = old_data.finish(requests)
    assert_equal(outdated.payload, String(Float64(11)))
    assert_true(right.deliver(requests, data, old_data, outdated))
    right.check_frame(MEAN_SQUARES, String(Float64(11)))
    # A dataset change alone invalidates a displayed result on refresh.
    data.replace(2, 7)
    assert_equal(old_data.evaluate(), 11.0)
    exchange(left, right, data)
    right.check_frame(MEAN_SQUARES, PENDING)
    assert_true(requests.should_deliver(outdated))
    assert_false(right.deliver(requests, data, old_data, outdated))
    var a = left.submit(requests, data)
    var cancelled = requests.pop_ready()
    assert_true(cancelled.matches(slow.handle))
    assert_equal(cancelled.status, TASK_CANCELLED)
    assert_false(requests.should_deliver(cancelled))
    var b = right.submit(requests, data)
    assert_true(left.runtime.move_focus(False))
    assert_equal(left.runtime.focus_id(), RUN)
    assert_equal(right.runtime.focus_id(), EDITOR)
    left.check_frame(MEAN_SQUARES, PENDING)
    right.check_frame(MEAN_SQUARES, PENDING)

    # Complete the second request first, then receive a duplicate
    # result from before the merge and a worker that missed cancellation.
    var latest = b.finish(requests)
    assert_false(left.deliver(requests, data, b, latest))
    assert_true(right.deliver(requests, data, b, latest))
    var current = a.finish(requests)
    assert_true(left.deliver(requests, data, a, current))
    assert_false(requests.should_deliver(held))
    assert_false(right.deliver(requests, data, earlier, held))
    assert_equal(slow.evaluate(), 15.0)
    assert_false(requests.complete(slow.handle, payload=String(slow.evaluate())))
    left.check_frame(MEAN_SQUARES, String(Float64(19)))
    right.check_frame(MEAN_SQUARES, String(Float64(19)))
    # A duplicate exchange must not hide completed results or move the
    # caret, selection or focus while there is no new evaluation pending.
    exchange(left, right, data)
    left.check_frame(MEAN_SQUARES, String(Float64(19)))
    right.check_frame(MEAN_SQUARES, String(Float64(19)))
    assert_equal(left.field.cursor, 4)
    assert_equal(right.field.selected_text(), "square")
    assert_equal(left.runtime.focus_id(), RUN)
    assert_equal(right.runtime.focus_id(), EDITOR)
    assert_true(requests.unmount_scope(LEFT))
    assert_false(requests.should_deliver(current))
    assert_true(requests.should_deliver(latest))
    assert_true(requests.unmount_scope(RIGHT))
    check_history(left.doc, right.doc)
    print("Shared formula replay passed", MEAN_SQUARES, "v", data.version, "=", latest.payload)
