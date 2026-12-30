from std.testing import assert_equal, assert_true, assert_raises
from moxi_math import MathEditorState, MathCommand
from replica import (
    LEFT, RIGHT, STRIDE, seed_update, replica, publish, merge, refresh, history, materialize,
)


def check_model() raises:
    var a = MathEditorState("frac(?, ?)")
    var b = MathEditorState("frac(?, ?)")
    var seed = seed_update(a.document)
    var left = replica(LEFT, seed)
    var right = replica(RIGHT, seed)
    a.document.next_id = LEFT * STRIDE
    b.document.next_id = RIGHT * STRIDE
    a.focus(a.document.nodes[a.document.root].children[0])
    b.focus(b.document.nodes[b.document.root].children[1])
    a.insert("α")
    b.insert("β")
    assert_true(publish(left, a.document))
    assert_true(publish(right, b.document))
    var tree = merge(left, right)
    assert_equal(tree.text(), "frac(α, β)")
    refresh(a, tree)
    refresh(b, tree)
    a.select(a.index())
    b.select(b.index())
    a.command(MathCommand.ROOT)
    b.command(MathCommand.SUPER)
    assert_true(publish(left, a.document))
    assert_true(publish(right, b.document))
    tree = merge(left, right)
    assert_equal(tree.text(), "frac(root(?, α), scripts(β, ?, empty(), ?, ?))")
    refresh(a, tree)
    refresh(b, tree)
    assert_true(history(left, a, False))
    assert_equal(merge(left, right).text(), "frac(α, scripts(β, ?, empty(), ?, ?))")
    assert_true(history(left, a, True))
    assert_equal(merge(left, right).text(), tree.text())
    assert_equal(materialize(right).text(), tree.text())
    print("PASS shared slots, nested structures, undo and redo")
    same_token()
    incompatible_matrix()


def same_token() raises:
    var a = MathEditorState("x")
    var b = MathEditorState("x")
    var seed = seed_update(a.document)
    var left = replica(LEFT, seed)
    var right = replica(RIGHT, seed)
    a.insert("a")
    b.insert("b")
    assert_true(publish(left, a.document))
    assert_true(publish(right, b.document))
    var tree = merge(left, right)
    assert_true(tree.text() == "ax" or tree.text() == "bx")
    assert_equal(materialize(left).text(), tree.text())
    assert_equal(materialize(right).text(), tree.text())
    print("PASS same-token conflict converges to one token value")


def incompatible_matrix() raises:
    var a = MathEditorState("matrix(row(x))")
    var b = MathEditorState("matrix(row(x))")
    var seed = seed_update(a.document)
    var left = replica(LEFT, seed)
    var right = replica(RIGHT, seed)
    a.document.next_id = LEFT * STRIDE
    b.document.next_id = RIGHT * STRIDE
    a.command(MathCommand.ADD_COLUMN)
    b.command(MathCommand.ADD_ROW)
    assert_true(publish(left, a.document))
    assert_true(publish(right, b.document))
    with assert_raises():
        _ = merge(left, right)
    assert_equal(materialize(left).text(), "matrix(row(x, ?))")
    assert_equal(materialize(right).text(), "matrix(row(x), row(?))")
    assert_true(history(right, b, False))
    assert_equal(merge(left, right).text(), "matrix(row(x, ?))")
    print("PASS incompatible rows and columns stay separate until undo and reconnect")
