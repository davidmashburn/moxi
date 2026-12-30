from moxi_math import MathCommand, MathPosition, MathEditor, MathEditorState, open_math_font, close_math_font
from replica import INITIAL, LEFT, RIGHT, seed_update, materialize
from moxi_math.view import MATH_COMMAND_BASE
from std.ffi import external_call
from std.testing import assert_true, assert_equal
from panel import BACK, FORWARD, LINK
from session import Peer, step
from test_replica import check_model


def capture(peer: Peer, var name: String) raises:
    peer.activate()
    assert_true(external_call["moxi_math_probe_capture", Int32](name.as_c_string_span().ptr()) != 0)


def click(peer: Peer, target: Int) raises:
    peer.activate()
    var r = peer.app.view.bounds_for(target)
    for phase in [0, 2]:
        assert_true(external_call["moxi_math_probe_mouse", Int32](r.x+r.width/2, r.y+r.height/2, Int32(phase)) != 0)


def key(peer: Peer, var value: String, modifiers: Int = 0) raises:
    peer.activate()
    assert_true(external_call["moxi_math_probe_key", Int32](value.as_c_string_span().ptr(), Int32(modifiers), Int32(0)) != 0)


def both(a: Peer, b: Peer, expected: String) raises:
    assert_equal(a.app.component.notation(), expected)
    assert_equal(b.app.component.notation(), expected)
    assert_equal(materialize(a.doc).text(), expected)
    assert_equal(materialize(b.doc).text(), expected)


def pointer(editor: MathEditor, token: String, offset: Int, phase: Int) raises:
    ref layout = editor.layout.snapshot
    for node in editor.state.document.nodes:
        if node.text == token:
            var r = layout.caret(MathPosition(node.id, offset))
            var v = editor.viewport
            var x = v.x + max(Float32(0), (v.width-layout.width*editor.zoom)/2) - editor.scroll_x
            var y = v.y + max(Float32(0), (v.height-layout.height*editor.zoom)/2)
            assert_true(external_call["moxi_math_probe_mouse", Int32](
                x+r.x*editor.zoom, y+(r.y+r.height/2)*editor.zoom, Int32(phase)
            ) != 0)
            return
    raise Error("Missing replay target")


def replay(mut a: Peer, mut b: Peer) raises:
    check_model()
    _ = step(a, b)
    capture(a, "alice")
    capture(b, "bob")
    click(a, LINK)
    _ = step(a, b)
    assert_true(not b.app.component.connected)
    key(a, "a")
    key(b, "b")
    _ = step(a, b)
    var top = String("row(scripts(ax, ?, 2, ?, ?), +, 1)")
    var bottom = String("root(?, row(by, +, 1))")
    assert_equal(a.app.component.notation(), "frac(" + top + ", root(?, row(y, +, 1)))")
    assert_equal(b.app.component.notation(), "frac(row(scripts(x, ?, 2, ?, ?), +, 1), " + bottom + ")")
    click(b, LINK)
    _ = step(a, b)
    both(a, b, "frac(" + top + ", " + bottom + ")")
    capture(a, "merged")
    for _ in range(3):
        key(a, ".", 2)
        key(b, ".", 2)
    _ = step(a, b)
    capture(a, "selections")
    capture(b, "selections-b")
    click(a, LINK)
    _ = step(a, b)
    click(a, MATH_COMMAND_BASE + MathCommand.ROOT.value)
    click(b, MATH_COMMAND_BASE + MathCommand.SUPER.value)
    _ = step(a, b)
    capture(a, "left")
    capture(b, "right")
    var radical = "root(?, " + top + ")"
    assert_equal(a.app.component.notation(), "frac(" + radical + ", " + bottom + ")")
    assert_equal(b.app.component.notation(), "frac(" + top + ", scripts(" + bottom + ", ?, empty(), ?, ?))")
    key(b, "3")
    _ = step(a, b)
    click(b, LINK)
    _ = step(a, b)
    var cube = "scripts(" + bottom + ", ?, 3, ?, ?)"
    var joint = "frac(" + radical + ", " + cube + ")"
    both(a, b, joint)
    capture(a, "joint-a")
    capture(b, "joint-b")
    key(a, "z", 2)
    _ = step(a, b)
    both(a, b, "frac(" + top + ", " + cube + ")")
    capture(b, "undo")
    capture(a, "undo-a")
    click(a, FORWARD)
    _ = step(a, b)
    both(a, b, joint)
    print("PASS independent native typing, structure selection, merge, keyboard undo and button redo")

    a.activate()
    pointer(a.app.component.editor, "by", 0, 0)
    pointer(a.app.component.editor, "by", 2, 1)
    pointer(a.app.component.editor, "by", 2, 2)
    _ = step(a, b)
    capture(b, "range")
    capture(a, "range-a")
    key(a, "t")
    _ = step(a, b)
    both(a, b, joint.replace("by", "t"))
    click(a, BACK)
    _ = step(a, b)
    both(a, b, joint)
    print("PASS drag across denominator token, edit at pointer, undo mine")

    key(b, "a", 2)
    _ = step(a, b)
    click(b, MATH_COMMAND_BASE + MathCommand.MATRIX.value)
    _ = step(a, b)
    key(b, ",", 2)
    _ = step(a, b)
    both(a, b, "matrix(row(" + joint + ", ?))")
    key(b, "q")
    _ = step(a, b)
    both(a, b, "matrix(row(" + joint + ", q))")
    capture(a, "matrix")
    capture(b, "matrix-b")
    b.window.close()
    _ = step(a, b)
    assert_true(not a.app.component.peer_open)
    key(a, "a", 2)
    key(a, "v")
    _ = step(a, b)
    assert_equal(a.app.component.notation(), "v")
    a.window.close()
    assert_true(not step(a, b))
    print("PASS shared matrix, placeholder, closing one window and editing the survivor")


def main() raises:
    open_math_font("assets/math/STIXTwoMath-Regular.otf")
    try:
        var seed = seed_update(MathEditorState(INITIAL).document)
        var a = Peer(LEFT, seed)
        var b = Peer(RIGHT, seed)
        replay(a, b)
    finally:
        close_math_font()
