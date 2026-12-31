"""Track a known editable target through one explicit stack operation."""

from std.ffi import external_call
from std.sys import argv
from std.testing import assert_equal, assert_true, assert_false
from moxi.host_documents import DocumentTransfer
from moxi_vector.studio import Studio
from studio_fixture import fixture, check, GOLD
from studio_review import Opening, Review, Address
import base
import recovery

comptime TEAL = 0x087F81
comptime EDIT = "edit"
comptime REPLAY = "replay"
comptime COPY = "copy"
comptime TRIANGLE = "triangle"
comptime TINT = "tint"
comptime UNDONE = "undone"


def save_copy(book: Studio, handle: Int) raises:
    var cursor = base.CopyCursor()
    while not cursor.advance(book, 320, 200, DocumentTransfer(handle)):
        pass


@fieldwise_init
struct Openings:
    var serial: Int

    def restore(mut self, *, manifest: Bool = True) raises -> Opening:
        var book = Studio()
        var log = recovery.Recovery()
        while log.refresh(book):
            pass
        assert_equal(log.status, recovery.READY)
        assert_true(log.has_header)
        assert_equal(log.base_remaining, 0 if manifest else -1)
        assert_equal(log.page_width, Float32(320))
        assert_equal(log.page_height, Float32(200))
        self.serial += 1
        return Opening(self.serial, 0, book^, log^)


def writes() -> Int:
    return external_call["studio_trial_writes", Int]()


def refused(mut review: Review, mut drawing: Opening, shown: Address, confirmed: Bool) raises:
    var count = writes()
    var revision = drawing.book.revision
    var pending = review.pending()
    assert_false(review.apply(drawing, shown, confirmed))
    assert_equal(writes(), count)
    assert_equal(drawing.book.revision, revision)
    assert_equal(review.pending(), pending)


def edit(mut host: Openings, mut drawing: Opening) raises:
    check(drawing.book, False, False, False, 0)
    assert_true(drawing.log.admit_move(1))
    assert_true(drawing.book.move_marks([2], 12.25, -3.5))
    drawing.log.move([2], 12.25, -3.5)
    assert_equal(drawing.log.status, recovery.SAVING)
    var review = Review(drawing, 0, TEAL)
    var original = review.display()
    refused(review, drawing, original, False)

    # Same drawing reopened, same pending number, curve, revision and colors.
    var reopened = host.restore()
    var second = Review(reopened, 0, TEAL)
    var other = second.display()
    assert_true(other.opening != original.opening)
    other.opening = original.opening
    assert_true(other == original)
    refused(review, reopened, original, True)
    refused(review, drawing, second.display(), True)
    check(reopened.book, False, False, True, 1)

    review.raise_one(drawing)
    var shown = review.display()
    assert_equal(shown.slot, 1)
    assert_equal(shown.curve, original.curve)
    assert_false(original.valid(drawing))
    refused(review, drawing, original, True)
    var wrong = shown
    wrong.slot = 0
    wrong.curve = drawing.book.marks[wrong.slot].curve
    assert_true(wrong.curve != shown.curve)
    assert_true(wrong.valid(drawing))  # Another valid gold shape in the same opening.
    refused(review, drawing, wrong, True)
    wrong = shown
    wrong.after ^= UInt32(0x100)
    refused(review, drawing, wrong, True)
    wrong = shown
    wrong.after ^= UInt32(1)
    refused(review, drawing, wrong, True)
    assert_true(review.pending())
    check(drawing.book, True, False, True, 2)

    var count = writes()
    assert_true(review.apply(drawing, shown, True))
    assert_equal(writes(), count+1)
    assert_false(review.pending())
    refused(review, drawing, shown, True)
    check(drawing.book, True, True, True, 3)
    assert_true(drawing.log.admit(recovery.HISTORY_BYTES))
    drawing.book.undo()
    drawing.log.history(recovery.UNDO_RECORD)
    assert_equal(drawing.log.status, recovery.SAVING)
    check(drawing.book, True, False, True, 2)
    assert_false(shown.valid(drawing))  # Same slot and color after undo.
    refused(review, drawing, shown, True)
    assert_true(drawing.log.admit(recovery.HISTORY_BYTES))
    drawing.book.redo()
    drawing.log.history(recovery.REDO_RECORD)
    assert_equal(drawing.log.status, recovery.SAVING)
    check(drawing.book, True, True, True, 3)
    save_copy(drawing.book, 1)
    print("edit passed: wrong opening, path, RGB, alpha and replay refused; restack 0 -> 1, one fill, native undo/redo")


def check_host(mut host: Openings, mode: String) raises:
    # save_gate emits an archive header and append operations, with no manifest.
    var drawing = host.restore(manifest=False)
    ref book = drawing.book
    assert_equal(len(book.marks), 1)
    assert_true(book.can_touch(0))
    assert_true(book.marks[0].filled)
    assert_equal(len(book.marks[0].points), 3)
    var x: List[Int] = [10, 55, 22]
    var y: List[Int] = [10, 10, 45]
    for i in range(3):
        var point = book.marks[0].points[i]
        assert_equal(point.x, Float64(x[i]))
        assert_equal(point.y, Float64(y[i]))
        assert_equal(point.width, Float64(1))
    var teal = UInt32(0x087F817F)
    assert_equal(book.marks[0].color, teal if mode == TINT else GOLD)
    assert_equal(book.cursor, 2 if mode == TINT else 1)
    assert_equal(book.can_redo(), mode == UNDONE)
    if mode == UNDONE:
        book.redo()
        assert_equal(book.marks[0].color, teal)
    if mode != TRIANGLE:
        book.undo()
        assert_equal(book.marks[0].color, GOLD)
    assert_equal(writes(), 0)
    print("native host prefix passed:", mode)


def main() raises:
    var mode = argv()[1]
    if mode == EDIT:
        var original = fixture(False, False, False)
        save_copy(original, 0)
    var host = Openings(0)
    if mode == TRIANGLE or mode == TINT or mode == UNDONE:
        check_host(host, mode)
        return
    var drawing = host.restore()
    if mode == EDIT:
        edit(host, drawing)
    elif mode == REPLAY:
        check(drawing.book, True, True, True, 3)
        drawing.book.undo()
        check(drawing.book, True, False, True, 2)
        drawing.book.undo()
        check(drawing.book, False, False, True, 1)
        drawing.book.undo()
        check(drawing.book, False, False, False, 0)
        for _ in range(3):
            drawing.book.redo()
        check(drawing.book, True, True, True, 3)
        print("journal replay passed: three native undo steps and redo")
    else:
        assert_equal(mode, COPY)
        check(drawing.book, True, True, True, 0)
        assert_true(drawing.book.move_marks([2], 8, 1))
        assert_equal(drawing.book.offset(2).x, Float64(20.25))
        drawing.book.undo()
        check(drawing.book, True, True, True, 0)
        print("editable copy passed: history reset, pressure stroke moved again and undone")
