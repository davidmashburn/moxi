"""Exercise the trusted gesture adapter without a window."""

from std.testing import assert_equal, assert_false, assert_true
from moxi import CALLER_AGENT, CALLER_SYSTEM, CAPABILITY_REQUIRES_APPROVAL
from moxi_vector.archive import encode_mark
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark
from ymo.binary import bytes_equal
from ymo.doc import get_item
from duet import (
    Duet, FIRST, SECOND, SYNC, UNDO, REDO, REFLECT, ACCEPT, DISMISS, SIDE,
    TEAL, VIOLET, CORAL, DRAW, READ, PROPOSE, APPLY, BACK, FORWARD, LINK, EXCHANGE, SAVE,
)


def _stroke(color: Int, x: Float64 = 23) -> Mark:
    return Mark([InkVertex(x, 39, 6), InkVertex(60, 50, 3)], UInt32(color))


@no_inline
def _check(app: Duet, artist: Int, colors: List[Int]) raises:
    var drawing = app.picture(artist)
    assert_equal(len(drawing.marks), len(colors))
    for i in range(len(colors)):
        assert_equal(Int(drawing.marks[i].color), colors[i])


@no_inline
def _pair(app: Duet, colors: List[Int]) raises:
    _check(app, FIRST, colors)
    _check(app, SECOND, colors)
    var a = app.picture(FIRST)
    var b = app.picture(SECOND)
    for i in range(len(colors)):
        assert_true(bytes_equal(encode_mark(a.marks[i]), encode_mark(b.marks[i])))


@no_inline
def _collaborate() raises:
    var app = Duet()
    assert_false(app.linked)
    app.draw(FIRST, _stroke(TEAL))
    app.draw(SECOND, _stroke(VIOLET))
    _check(app, FIRST, [TEAL])
    _check(app, SECOND, [VIOLET])
    app.act(FIRST, SYNC, 0)
    assert_true(app.linked)
    _pair(app, [TEAL, VIOLET])
    assert_equal(app._bus.approval_counter, 3)
    assert_equal(app._bus.last_invocation.caller, CALLER_SYSTEM)
    assert_equal(app._bus.last_invocation.approval_token, "")
    var prior = app._artists[FIRST].strokes.update()
    app.act(FIRST, REFLECT, 0)
    var id = app.ticket(FIRST)
    assert_true(id > 0)
    assert_equal(app.ticket(SECOND), 0)
    assert_equal(app._bus.approval_counter, 4)
    assert_equal(app._bus.last_invocation.capability_name, PROPOSE)
    assert_equal(app._bus.last_invocation.caller, CALLER_AGENT)
    assert_equal(app._bus.last_invocation.approval_token, "")
    assert_true(bytes_equal(prior, app._artists[FIRST].strokes.update()))
    var preview = app.preview(FIRST)
    assert_equal(Int(preview.color), CORAL)
    assert_equal(len(preview.points), 2)
    assert_equal(preview.points[0].x, Float64(SIDE - 23))
    assert_equal(preview.points[1].y, Float64(50))
    assert_equal(preview.points[1].width, Float64(3))
    app.draw(SECOND, _stroke(VIOLET, 120))
    _pair(app, [TEAL, VIOLET, VIOLET])
    assert_equal(app.ticket(FIRST), id)
    app.act(SECOND, ACCEPT, id)
    app.act(FIRST, DISMISS, id + 1)
    assert_equal(app.ticket(FIRST), id)
    app.act(FIRST, ACCEPT, id)
    app.act(FIRST, ACCEPT, id)
    _pair(app, [TEAL, VIOLET, VIOLET, CORAL])
    assert_equal(app._bus.approval_counter, 6)
    assert_equal(app.ticket(FIRST), 0)
    app.act(FIRST, UNDO, 0)
    _pair(app, [TEAL, VIOLET, VIOLET])
    assert_true(app.can_redo(FIRST))
    assert_false(app.can_redo(SECOND))
    app.act(FIRST, REDO, 0)
    _pair(app, [TEAL, VIOLET, VIOLET, CORAL])
    app.act(FIRST, REFLECT, 0)
    assert_equal(app.preview(FIRST).points[0].x, Float64(SIDE - 23))
    var again = app.ticket(FIRST)
    app.act(FIRST, DISMISS, again)
    app.act(FIRST, ACCEPT, again)
    assert_equal(app.ticket(FIRST), 0)
    app.act(FIRST, SYNC, 0)
    app.act(SECOND, UNDO, 0)
    _check(app, FIRST, [TEAL, VIOLET, VIOLET, CORAL])
    app.act(SECOND, SYNC, 0)
    _pair(app, [TEAL, VIOLET, CORAL])
    print("Two offline strokes merged. Private reflection, peer edit, apply once and local history passed.")


@no_inline
def _targets() raises:
    var app = Duet()
    app.draw(FIRST, _stroke(TEAL))
    app.act(FIRST, REFLECT, 0)
    var old = app.ticket(FIRST)
    app.draw(FIRST, _stroke(TEAL, 91))
    ref doc = app._artists[FIRST].strokes._doc
    # ymo emits one ContentBinary item per mark. Adjacent binary items do
    # not coalesce, so the first clock must still address the original.
    var clock = app._artists[FIRST].clock
    var first = get_item(doc, doc.store.client_id, clock)
    var next = get_item(doc, doc.store.client_id, clock + 1)
    assert_equal(first.length, 1)
    assert_equal(next.length, 1)
    assert_equal(next.clock, first.clock + 1)
    app.draw(SECOND, _stroke(VIOLET))
    app.act(FIRST, SYNC, 0)
    app.act(FIRST, ACCEPT, old)
    _pair(app, [TEAL, TEAL, VIOLET, CORAL])
    var drawing = app.picture(SECOND)
    assert_equal(drawing.marks[3].points[0].x, Float64(SIDE - 23))
    app.act(FIRST, REFLECT, 0)
    assert_equal(app.preview(FIRST).points[0].x, Float64(SIDE - 91))
    old = app.ticket(FIRST)
    for _ in range(2):
        app.act(FIRST, UNDO, 0)
        app.act(FIRST, UNDO, 0)
        app.act(FIRST, REDO, 0)
        app.act(FIRST, REDO, 0)
    assert_equal(app.ticket(FIRST), 0)
    app.act(FIRST, ACCEPT, old)
    _pair(app, [TEAL, TEAL, VIOLET, CORAL])

    var isolated = Duet()
    isolated.draw(FIRST, _stroke(TEAL))
    isolated.act(FIRST, REFLECT, 0)
    old = isolated.ticket(FIRST)
    isolated.act(FIRST, UNDO, 0)
    assert_equal(isolated.ticket(FIRST), 0)
    isolated.draw(FIRST, _stroke(TEAL))
    isolated.act(FIRST, REFLECT, 0)
    var fresh = isolated.ticket(FIRST)
    assert_true(fresh != old and fresh > 0)
    isolated.act(FIRST, ACCEPT, old)
    assert_equal(isolated.ticket(FIRST), fresh)
    _check(isolated, FIRST, [TEAL])
    # Bypass the adapter's eager invalidation to test the final item check.
    var before = isolated.picture(FIRST)
    isolated._artists[FIRST].strokes.undo()
    isolated._artists[FIRST].strokes.append(_stroke(TEAL))
    var after = isolated.picture(FIRST)
    assert_true(bytes_equal(encode_mark(before.marks[0]), encode_mark(after.marks[0])))
    var count = isolated._bus.approval_counter
    isolated.act(FIRST, ACCEPT, fresh)
    assert_equal(isolated._bus.approval_counter, count)
    assert_equal(isolated.ticket(FIRST), 0)
    _check(isolated, FIRST, [TEAL])
    print("Same index, color and bytes survived replacement. Old review rejected by item identity.")


@no_inline
def _permissions() raises:
    var app = Duet()
    app.draw(FIRST, _stroke(VIOLET))
    app.draw(FIRST, _stroke(TEAL, -1))
    app.draw(FIRST, Mark([], UInt32(TEAL)))
    assert_equal(app._bus.approval_counter, 0)
    assert_false(app._allow(READ, FIRST, CALLER_AGENT, False))
    assert_equal(app._bus.last_result.status, CAPABILITY_REQUIRES_APPROVAL)
    assert_false(app.approve_save(-1))
    assert_false(app._allow(SAVE, SECOND, CALLER_AGENT, False))
    app.set_enabled(SAVE, False)
    assert_false(app.approve_save(FIRST))
    app.set_enabled(SAVE, True)
    assert_true(app.approve_save(SECOND))
    app.set_enabled(DRAW, False)
    app.draw(FIRST, _stroke(TEAL))
    assert_false(app.can_undo(FIRST))
    app.set_enabled(DRAW, True)
    app.draw(FIRST, _stroke(TEAL))
    app.set_enabled(LINK, False)
    app.act(FIRST, SYNC, 0)
    assert_false(app.linked)
    app.set_enabled(LINK, True)
    app.act(FIRST, SYNC, 0)
    app.act(SECOND, REFLECT, 0)
    assert_equal(app.ticket(SECOND), 0)
    for name in [String(READ), String(PROPOSE), String(APPLY)]:
        app.act(FIRST, REFLECT, 0)
        var old = app.ticket(FIRST)
        assert_true(old > 0)
        app.set_enabled(name, False)
        assert_equal(app.ticket(FIRST), 0)
        app.act(FIRST, REFLECT, 0)
        var id = app.ticket(FIRST)
        if name == APPLY:
            assert_true(id > 0)
            app.act(FIRST, ACCEPT, id)
            app.act(FIRST, DISMISS, id)
        else:
            assert_equal(id, 0)
        app.set_enabled(name, True)
        app.act(FIRST, ACCEPT, old)
        _pair(app, [TEAL])
    app.set_enabled(BACK, False)
    app.act(FIRST, UNDO, 0)
    _pair(app, [TEAL])
    app.set_enabled(BACK, True)
    app.act(FIRST, UNDO, 0)
    app.set_enabled(FORWARD, False)
    app.act(FIRST, REDO, 0)
    _pair(app, [])
    app.set_enabled(EXCHANGE, False)
    app.set_enabled(EXCHANGE, True)
    app.draw(SECOND, _stroke(VIOLET))
    assert_false(app.linked)
    _check(app, FIRST, [])
    _check(app, SECOND, [VIOLET])
    print("Revocation blocked drawing, read, proposal, acceptance, undo, redo and link delivery.")


def main() raises:
    _collaborate()
    _targets()
    _permissions()
