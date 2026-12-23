"""Receipt ownership and history checks, using the real model without a window."""
from std.testing import assert_equal, assert_true
from model import *
from fit_report import FitReceipt, complete


def doc_signature(doc: Document) -> String:
    var result = String(doc.parameters.peak, "/", doc.parameters.turn, "/", doc.kind.value, "/", doc.length, "/", doc.note, "/", doc.note_x, "/", doc.note_y)
    for value in doc.target:
        result += String("/", value)
    return result


def signature(studio: Studio) -> String:
    var result = String(doc_signature(studio.doc), "|", studio.revision, "|", studio.message, "|", studio.time, "|", studio.playing, "|", studio.knot, "|", studio.dragging)
    for doc in studio.undo_stack:
        result += String("|undo:", doc_signature(doc))
    for doc in studio.redo_stack:
        result += String("|redo:", doc_signature(doc))
    for value in studio.draft:
        result += String("|draft:", value)
    result += String("|search:", studio.search.state.value, "/", studio.search.revision, "/", studio.search.next, "/", studio.search.selected, "/", studio.search.best_error)
    for value in studio.search.target:
        result += String("/target:", value)
    for candidate in studio.search.choices:
        result += String("/choice:", candidate.parameters.peak, "/", candidate.parameters.turn, "/", candidate.error)
    return result


def main() raises:
    var s = Studio()
    s.formalize()
    s.request()
    complete(s)
    s.search.selected = 1
    var untouched = signature(s)
    var receipt = FitReceipt(s)
    receipt.write()
    assert_equal(signature(s), untouched)
    var before = s.doc.parameters
    var target = s.doc.target.copy()
    s.apply()
    assert_true(s.doc.parameters == receipt.proposal)
    assert_equal(len(s.undo_stack), 2)
    s.undo()
    assert_true(s.doc.parameters == before)
    s.redo()
    assert_true(s.doc.parameters == receipt.proposal)
    s.knot = 3
    s.edit_target(120)
    var frozen_proposal = receipt.proposal
    s.edit_parameters(-5, 1)
    assert_true(receipt.before == before)
    assert_true(receipt.proposal == frozen_proposal)
    assert_true(receipt.proposal != s.doc.parameters)
    assert_equal(receipt.target[3], target[3])
    var copied = receipt
    receipt.target[3] = -20
    assert_equal(copied.target[3], target[3])
    print("PASS receipt: full studio signature unchanged by capture/write; frozen target and pair; copy owns target; apply/undo/redo retained")

    var n = Studio()
    n.formalize()
    n.request()
    complete(n)
    n.apply()
    n.edit_length(10)
    n.undo()
    n.request()
    complete(n)
    var no_op_revision = n.revision
    var no_op_undo = len(n.undo_stack)
    var no_op_redo = len(n.redo_stack)
    var no_op_snapshot = signature(n)
    var no_op = FitReceipt(n)
    no_op.write()
    assert_equal(signature(n), no_op_snapshot)
    assert_true(no_op.before == no_op.proposal)
    n.apply()
    assert_equal(n.revision, no_op_revision)
    assert_equal(len(n.undo_stack), no_op_undo)
    assert_equal(len(n.redo_stack), no_op_redo)
    n.redo()
    assert_equal(n.doc.length, 130)
    n.undo()
    assert_equal(n.doc.length, 120)
    print("PASS receipt no-op: inspection and identical apply preserve revision, undo, redo; redo/undo still usable")

    n.knot = 3
    n.edit_target(120)
    n.request()
    complete(n)
    assert_true(n.search.state == SolveState.FAILED)
    var failed_snapshot = signature(n)
    var failed = FitReceipt(n)
    failed.write()
    assert_equal(signature(n), failed_snapshot)
    assert_true(failed.best_error > FIT_TOLERANCE)
    assert_equal(failed.evaluated, SEARCH_SIZE)
    print("PASS receipt failure: complete finite grid, scoped claim, inspection unchanged")

    n.edit_length(10)
    var rejected = False
    try:
        var stale = FitReceipt(n)
    except:
        rejected = True
    assert_true(rejected)
    n.request()
    rejected = False
    try:
        var unfinished = FitReceipt(n)
    except:
        rejected = True
    assert_true(rejected)
    print("PASS receipt guards: stale and running searches refused")
