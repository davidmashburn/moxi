"""One scripted Duet opening per process in a trusted disposable directory."""

from std.sys import argv
from std.testing import assert_equal, assert_false, assert_true
from moxi import CALLER_SYSTEM, CALLER_UI
from moxi_vector.archive import encode_mark
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark
from ymo.binary import bytes_equal
from ymo.doc import Doc
from catchup_ymo import _hidden, _pending, _stroke, HIDDEN
from duet import (
    Duet, FIRST, SECOND, VIOLET, LINK, EXCHANGE, REFLECT, ACCEPT, UNDO, REDO, _advance,
)
from duet_export import drawing_svg
from duet_sample import body, wing
from marks import ROOT, Strokes


comptime RECEIVE = "relay.receive"
comptime A0 = "a0"
comptime B0 = "b0"
comptime B1 = "b1"
comptime A1 = "a1"
comptime B2 = "b2"
comptime BEFORE = "before"
comptime PREVIEW = "preview"
comptime REVIEW = "review"
comptime ACCEPTED = "accepted"
comptime UNDONE = "undone"
comptime RESTORED = "restored"


def _read(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def _same(left: String, right: String, suffix: String) raises:
    assert_true(bytes_equal(_read(left + suffix), _read(right + suffix)))


@no_inline
def _start(mut app: Duet, side: Int, writer: Int, prior: String = "") raises:
    app._artists[side].strokes = Strokes(writer)
    if prior != "":
        app._artists[side].strokes.receive(_read(prior + ".private"))
    assert_false(_pending(app._artists[side].strokes._doc))
    assert_equal(app._artists[side].strokes._doc.store.client_id, writer)
    assert_equal(app.ticket(side), 0)
    assert_false(app.can_undo(side) or app.can_redo(side) or app.linked)


@no_inline
def _receive(mut app: Duet, side: Int, source: String) raises:
    # This host has a one-shot Receive gesture distinct from continuous Link.
    if not app._allow(RECEIVE, side, CALLER_UI, True):
        raise Error("Receive denied")
    # The runner gives us one complete, reassembled checked update.
    var wire = _read(source + ".recv")
    assert_false(_hidden(wire))
    app._artists[side].strokes.receive(wire)
    assert_false(_pending(app._artists[side].strokes._doc))


@no_inline
def _emit(mut app: Duet, side: Int, name: String, count: Int) raises:
    # Script one Link gesture for this output only. Never link the spare page.
    if not app._allow(LINK, side, CALLER_UI, True):
        raise Error("Share denied")
    if not app._allow(EXCHANGE, side, CALLER_SYSTEM, False):
        raise Error("Exchange denied")
    if not app.approve_save(side):
        raise Error("Save denied")
    assert_false(app.linked)
    var picture = app.picture(side)
    assert_equal(len(picture.marks), count)
    var mirror = Doc(103, ROOT, "array")
    _advance(mirror, app._artists[side].strokes._doc)
    var wire = mirror.encode_update()
    assert_false(_hidden(wire))
    var live = app._artists[side].strokes.update()
    var svg = drawing_svg(app, side)
    with open(name + ".private", "w") as f:
        f.write_bytes(live[:])
    with open(name + ".bin", "w") as f:
        f.write_bytes(wire[:])
    with open(name + ".svg", "w") as f:
        f.write(svg)
    print(name, "marks", count, "private", len(live), "checked", len(wire))


@no_inline
def _a0(mut app: Duet) raises:
    _start(app, FIRST, 11)
    for tag in [10, 20, 30, HIDDEN]:
        app.draw(FIRST, _stroke(tag))
    app.act(FIRST, UNDO, 0)
    assert_true(_hidden(app._artists[FIRST].strokes.update()))
    app.act(FIRST, REFLECT, 0)
    assert_true(app.ticket(FIRST) > 0)
    _emit(app, FIRST, A0, 3)


@no_inline
def _a1(mut app: Duet) raises:
    _start(app, FIRST, 31, A0)
    app.act(FIRST, REFLECT, 0)
    assert_equal(app.ticket(FIRST), 0)  # Old teal belongs to a prior opening.
    var saved = app._artists[FIRST].strokes.update()
    app.set_enabled(RECEIVE, False)
    var denied = False
    try:
        _receive(app, FIRST, B0)
    except:
        denied = True
    assert_true(denied)
    assert_true(bytes_equal(saved, app._artists[FIRST].strokes.update()))
    app.set_enabled(RECEIVE, True)
    _receive(app, FIRST, B0)
    assert_false(app.can_undo(FIRST))
    app.draw(FIRST, wing(5))
    _emit(app, FIRST, BEFORE, 5)
    app.act(FIRST, REFLECT, 0)
    var ticket = app.ticket(FIRST)
    assert_true(ticket > 0)
    var reflection = encode_mark(app.preview(FIRST))
    _emit(app, FIRST, PREVIEW, 5)
    _same(BEFORE, PREVIEW, ".bin")
    _same(BEFORE, PREVIEW, ".svg")
    _same(BEFORE, PREVIEW, ".private")

    _receive(app, FIRST, B1)
    _emit(app, FIRST, REVIEW, 6)
    assert_equal(app.ticket(FIRST), ticket)
    assert_true(bytes_equal(reflection, encode_mark(app.preview(FIRST))))
    var approvals = app._bus.approval_counter
    app.act(FIRST, ACCEPT, ticket)
    assert_equal(app._bus.approval_counter, approvals + 1)
    assert_equal(app.ticket(FIRST), 0)
    var revision = app.revision(FIRST)
    app.act(FIRST, ACCEPT, ticket)
    assert_equal(app.revision(FIRST), revision)
    assert_equal(app._bus.approval_counter, approvals + 1)
    _emit(app, FIRST, ACCEPTED, 7)
    app.act(FIRST, UNDO, 0)
    _emit(app, FIRST, UNDONE, 6)
    _same(REVIEW, UNDONE, ".svg")
    app.act(FIRST, REDO, 0)
    _emit(app, FIRST, RESTORED, 7)
    _same(ACCEPTED, RESTORED, ".svg")


def main() raises:
    var args = argv()
    if len(args) != 2:
        raise Error("Expected one relay step")
    var app = Duet()
    app._register(RECEIVE, "Receive the selected snapshot once")
    if args[1] == A0:
        _a0(app)
    elif args[1] == B0:
        _start(app, SECOND, 22)
        app.draw(SECOND, body(5))
        _emit(app, SECOND, B0, 1)
    elif args[1] == B1:
        _start(app, SECOND, 42, B0)
        _receive(app, SECOND, A0)
        assert_false(app.can_undo(SECOND))
        app.draw(SECOND, Mark([InkVertex(200, 137, 5)], UInt32(VIOLET)))
        _emit(app, SECOND, B1, 5)
    elif args[1] == A1:
        _a1(app)
    elif args[1] == B2:
        _start(app, SECOND, 62, B1)
        _receive(app, SECOND, RESTORED)
        var merged = app._artists[SECOND].strokes.update()
        _receive(app, SECOND, RESTORED)
        assert_true(bytes_equal(merged, app._artists[SECOND].strokes.update()))
        assert_false(app.can_undo(SECOND) or app.can_redo(SECOND))
        _emit(app, SECOND, B2, 7)
    else:
        raise Error("Unknown relay step")
