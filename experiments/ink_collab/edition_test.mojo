"""An edition starts with a fresh two-fill seed in a real local mailbox."""

from std.collections import List
from std.os.path import exists
from std.sys import argv
from std.testing import assert_equal, assert_false, assert_raises, assert_true
from ymo.any import any_at
from ymo.binary import Reader, bytes_equal
from ymo.doc import decode_update
from ymo.journal import Journal
from edition import fresh_edition, publish_edition
from live import Live, SHARE, PAUSE, RECEIVE, private_path
from mailbox import Mailbox, create_room
from replica import Replica, DEFAULT_RGB, LEFT_WING, RIGHT_WING
from session import NO_REQUEST
from workspace import (
    A_LEFT, A_RIGHT, A_UNDO, CONFIRM, PAIR, PIN, PREVIEW, SUGGEST,
    TEAL, IRIS, CORAL,
)

comptime ORIGINAL = "original"
comptime EDITION = "edition"
comptime AUTHOR = 2
comptime GUEST = 1
comptime CONTENT_ANY = 8


def _press(mut app: Live, action: Int) raises:
    var id = app.w.a.pending
    var generation = app.generation
    var pins = app.w.pins.revision
    var offers = app.last.revision
    app.dispatch(action, id, generation, pins, offers)


def _colors(app: Live, left: Int, right: Int) raises:
    assert_equal(app.w.a.replica.color(LEFT_WING), left)
    assert_equal(app.w.a.replica.color(RIGHT_WING), right)


def _clean(app: Live) raises:
    assert_false(app.online or app.w.preview)
    assert_equal(app.w.a.pending, NO_REQUEST)
    assert_equal(app.w.pins.revision, 0)
    assert_false(app.last.available(LEFT_WING) or app.last.available(RIGHT_WING))


def _bytes(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def _frame(box: Mailbox) raises -> List[UInt8]:
    var db = Journal(box._outbox, expected=box._mine, read_only=True)
    return db.read(db.head(), box._route.member)


def _inspect(source: Replica, frame: List[UInt8]) raises:
    var reader = Reader(frame)
    # Pair's protocol, protocol version, room, session, epoch and roles.
    for _ in range(7):
        _ = reader.read_varuint()
    var size = reader.read_varuint()
    assert_equal(size, reader.remaining())
    var decoded = decode_update(reader.read_bytes(size))
    assert_equal(len(decoded.deletes), 0)
    assert_equal(len(decoded.blocks), 2)
    var writer = decoded.blocks[0].client
    assert_true(writer > 2 and writer != source._doc.store.client_id)
    assert_equal(source._doc.state(writer), 0)
    for wing in [LEFT_WING, RIGHT_WING]:
        var item = decoded.blocks[wing]
        assert_equal(item.client, writer)
        assert_equal(item.clock, wing)
        assert_equal(item.parent, String("ink.fills"))
        assert_equal(item.parent_sub, String("upper-left" if wing == LEFT_WING else "upper-right"))
        assert_equal(item.kind, CONTENT_ANY)
        assert_equal(item.length, 1)
        assert_equal(item.origin_client, -1)
        assert_equal(item.right_origin_client, -1)
        assert_equal(any_at(item.payload, 0).number, source.color(wing))
    print("Edition seed bytes", size, "two current RGBs, one new writer, zero deletions")


def _routes(svg: String, source: Live) raises:
    var published = Mailbox(EDITION, svg, AUTHOR, read_only=True)
    var guest = Mailbox(EDITION, svg, GUEST, read_only=True)
    var old_guest = Mailbox(ORIGINAL, svg, GUEST, read_only=True)
    assert_equal(published.published, 1)
    assert_equal(guest.published, 0)
    assert_false(exists(private_path(EDITION, guest)))
    assert_false(exists(private_path(EDITION, published)))
    var frame = _frame(published)
    _inspect(source.w.a.replica, frame)
    var check = Replica(77)
    var before = check.update()
    with assert_raises():
        old_guest._route.deliver(check, AUTHOR, frame)
    with assert_raises():
        guest._route.deliver(check, AUTHOR, _frame(source._mail))
    assert_true(bytes_equal(before, check.update()))


@no_inline
def _publish(source: Live, svg: String) raises:
    # This source really contains an undone, previously accepted color.
    var before = source.w.a.replica.update()
    var current = decode_update(before)
    var hidden = False
    for item in current.blocks:
        if item.kind == CONTENT_ANY and any_at(item.payload, 0).number == CORAL:
            hidden = True
    assert_true(hidden)
    var path = source._local._path + "/ink.db"
    var saved = _bytes(path)
    var outbox = _bytes(source._mail._outbox)
    var inbox = _bytes(source._mail._inbox)
    var pending = source.w.a.pending
    with assert_raises():
        publish_edition(ORIGINAL, svg, AUTHOR, ORIGINAL)
    with assert_raises():
        publish_edition(ORIGINAL, svg + " ", AUTHOR, EDITION)
    with assert_raises():
        publish_edition(ORIGINAL, svg, GUEST, EDITION)
    assert_false(exists(EDITION))
    publish_edition(ORIGINAL, svg, AUTHOR, EDITION)
    with assert_raises():
        publish_edition(ORIGINAL, svg, AUTHOR, EDITION)
    assert_true(bytes_equal(saved, _bytes(path)))
    assert_true(bytes_equal(outbox, _bytes(source._mail._outbox)))
    assert_true(bytes_equal(inbox, _bytes(source._mail._inbox)))
    assert_true(bytes_equal(before, source.w.a.replica.update()))
    assert_true(source.w.preview)
    assert_equal(source.w.a.pending, pending)
    assert_equal(source.w.pins.at(0).rgb, TEAL)
    _routes(svg, source)


@no_inline
def _follow(mut source: Live, svg: String) raises:
    # The other member can discover the edition before its author opens it.
    var guest = Live(EDITION, svg, GUEST)
    _clean(guest)
    _colors(guest, DEFAULT_RGB, DEFAULT_RGB)
    assert_false(guest.poll())
    assert_equal(guest.sent(), 0)
    _press(guest, RECEIVE)
    _colors(guest, DEFAULT_RGB, IRIS)
    assert_equal(guest.seen(), 1)
    assert_false(guest.online)
    assert_equal(guest.sent(), 0)
    assert_equal(Mailbox(EDITION, svg, GUEST, read_only=True).published, 0)
    var author = Live(EDITION, svg, AUTHOR)
    _clean(author)
    _colors(author, DEFAULT_RGB, IRIS)
    assert_equal(author.sent(), 1)
    assert_false(author.w.a.undo())
    assert_false(guest.w.a.undo())
    for wing in [LEFT_WING, RIGHT_WING]:
        assert_true(author.w.a.replica.version(wing) != source.w.a.replica.version(wing))
        assert_equal(guest.w.a.replica.version(wing), author.w.a.replica.version(wing))
    _press(author, SHARE)
    _press(author, A_LEFT)
    assert_false(guest.poll())
    _colors(guest, DEFAULT_RGB, IRIS)
    _press(guest, RECEIVE)
    _colors(guest, IRIS, IRIS)
    assert_false(guest.online)
    assert_false(guest.w.a.undo())
    _press(author, A_UNDO)
    _press(guest, RECEIVE)
    _colors(guest, DEFAULT_RGB, IRIS)
    assert_equal(guest.sent(), 0)
    assert_equal(Mailbox(EDITION, svg, GUEST, read_only=True).published, 0)
    _press(guest, SHARE)
    _press(guest, A_LEFT)
    assert_true(author.poll())
    _colors(author, TEAL, IRIS)
    assert_false(author.w.a.undo())
    _press(guest, A_UNDO)
    assert_true(author.poll())
    _colors(author, DEFAULT_RGB, IRIS)
    _press(author, A_LEFT)
    assert_true(guest.poll())
    _colors(guest, IRIS, IRIS)
    _colors(source, DEFAULT_RGB, IRIS)
    _press(source, A_RIGHT)
    _colors(source, DEFAULT_RGB, DEFAULT_RGB)
    assert_false(guest.poll())
    _colors(guest, IRIS, IRIS)


def main() raises:
    var args = argv()
    var svg: String
    with open(args[1], "r") as f:
        svg = f.read()
    create_room(ORIGINAL, svg)
    var source = Live(ORIGINAL, svg, AUTHOR)
    # Earlier published fill and private edited state intentionally differ.
    for action in [SHARE, A_LEFT, PAUSE, A_LEFT, A_RIGHT, SUGGEST, CONFIRM, A_UNDO, PAIR, PIN, PREVIEW]:
        _press(source, action)
    _colors(source, DEFAULT_RGB, IRIS)
    assert_false(source.online)
    assert_true(source.w.preview)
    assert_true(source.w.a.pending != NO_REQUEST)
    var detached = fresh_edition(source.w.a.replica)
    assert_false(detached.undo())
    assert_equal(detached.color(RIGHT_WING), IRIS)
    _publish(source, svg)
    _follow(source, svg)
    print("PASS clean edition, read-only source, route isolation, explicit sharing and local undo")
