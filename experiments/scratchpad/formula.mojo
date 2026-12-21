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
from ymo.doc import (
    Doc, Edit, RelativePosition, absolute_index, delete_edit, insert_edit,
    manager, redo, relative_from_index, stop_capturing, transact, undo,
)
from ymo.simulated import reconcile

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


struct Selection:
    var anchor: RelativePosition
    var cursor: RelativePosition

    def __init__(out self, doc: Doc, field: TextInputState) raises:
        # Forward selections stick to their interior. A caret stays just
        # after its preceding character when a peer appends a suffix.
        self.anchor = relative_from_index(doc, field.selection_start(), 0)
        self.cursor = relative_from_index(doc, field.cursor, -1)


struct View:
    var doc: Doc
    var field: TextInputState
    var runtime: ColumnRuntime
    var scope: RequestScopeHandle
    var output: String

    def __init__(out self, var doc: Doc, scope: RequestScopeHandle) raises:
        manager(doc)
        self.field = TextInputState(doc.to_string())
        self.doc = doc^
        self.scope = scope
        self.runtime = ColumnRuntime()
        self.output = PENDING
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
    def type_text(mut self, input: String) raises:
        assert_equal(self.runtime.focus_id(), EDITOR)
        var start = self.field.selection_start()
        var count = self.field.selection_end() - start
        assert_true(self.field.insert_text(input))
        var edits = List[Edit]()
        if count > 0:
            edits.append(delete_edit(start, count))
        edits.append(insert_edit(start, input))
        _ = transact(self.doc, edits)
        assert_equal(self.doc.to_string(), self.field.text)
        self.output = PENDING

    def refresh(mut self, selection: Selection) raises:
        var selected = self.field.has_selection()
        self.field.set_text(self.doc.to_string())
        self.field.cursor = absolute_index(self.doc, selection.cursor)
        if selected:
            self.field.anchor = absolute_index(self.doc, selection.anchor)
        self.output = PENDING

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
        return True


@no_inline
def exchange(mut left: View, mut right: View) raises:
    var a = Selection(left.doc, left.field)
    var b = Selection(right.doc, right.field)
    reconcile(left.doc, right.doc)
    left.refresh(a)
    right.refresh(b)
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


def main() raises:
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
    left.type_text(MEAN)
    stop_capturing(left.doc)
    right.type_text(" of ")
    right.type_text("square")
    stop_capturing(right.doc)
    right.field.anchor = 7
    left.check_frame(MEAN, PENDING)
    right.check_frame(SUM_SQUARES, PENDING)
    var earlier = right.submit(requests, data)
    var held = earlier.finish(requests)
    assert_equal(held.payload, String(Float64(55)))
    exchange(left, right)
    assert_equal(left.field.cursor, 4)
    assert_equal(right.field.anchor, 8)
    assert_equal(right.field.cursor, 14)
    assert_equal(right.field.selected_text(), "square")
    assert_true(requests.should_deliver(held))
    assert_false(right.deliver(requests, data, earlier, held))

    var old_data = right.submit(requests, data)
    data.replace(2, 7)
    var outdated = old_data.finish(requests)
    assert_equal(outdated.payload, String(Float64(11)))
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

    # Complete the second request first, then receive an already queued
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
    assert_true(requests.unmount_scope(LEFT))
    assert_false(requests.should_deliver(current))
    assert_true(requests.should_deliver(latest))
    assert_true(requests.unmount_scope(RIGHT))
    check_history(left.doc, right.doc)
    print("Shared formula replay passed", MEAN_SQUARES, "v", data.version, "=", latest.payload)
