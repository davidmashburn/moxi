"""Disposable headless process roles for live_crash.sh."""

from std.os import mkdir
from std.os.path import exists
from std.sys import argv
from std.testing import assert_equal, assert_true, assert_false
from std.time import sleep
from ymo.binary import bytes_equal
from live import Live, SHARE, private_path
from mailbox import Mailbox, create_room
from persistence import Persistence
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB
from workspace import A_LEFT, A_RIGHT, A_UNDO, TEAL

comptime ROOM = "room"
comptime PEER = "peer"
comptime WRITER = "writer"
comptime REOPEN = "reopen"
comptime BEFORE = "before"
comptime AFTER = "after"
comptime READY = "ready"
comptime EXITED = "exited"
comptime INSPECTED = "inspected"
comptime ORIGINAL = "original-client"


def _wait(marker: String) raises:
    for _ in range(1500):
        if exists(marker):
            return
        sleep(0.01)
    raise Error(String("Timed out waiting for ", marker))


@no_inline
def _press(mut app: Live, action: Int) raises:
    var request = app.w.a.pending
    var generation = app.generation
    var pins = app.w.pins.revision
    var offers = app.last.revision
    app.dispatch(action, request, generation, pins, offers)


def _client() raises -> Int:
    with open(ORIGINAL, "r") as file:
        return Int(file.read())


def _colors(app: Live, left: Int, right: Int) raises:
    assert_equal(app.w.a.replica.color(LEFT_WING), left)
    assert_equal(app.w.a.replica.color(RIGHT_WING), right)


@no_inline
def _writer(svg: String) raises:
    _wait(READY)
    var app = Live(ROOM, svg, 1)
    _press(app, SHARE)
    assert_equal(app.sent(), 1)
    assert_equal(app.seen(), 1)
    with open(ORIGINAL, "w") as file:
        file.write(String(app.w.a.replica._doc.store.client_id))
    _press(app, A_LEFT)
    raise Error("Publication returned despite an armed fault")


@no_inline
def _restart(svg: String, var head: Int) raises:
    _wait(INSPECTED)
    # Inspect the private commit independently before Live merges its outbox.
    var box = Mailbox(ROOM, svg, 1, read_only=True)
    assert_equal(box.published, head)
    var session = Persistence(private_path(ROOM, box), svg)
    var saved = session.restore(existing_only=True)
    assert_equal(saved.a.replica.color(LEFT_WING), TEAL)
    assert_equal(saved.a.replica.version(LEFT_WING), String(_client(), "/0"))
    var app = Live(ROOM, svg, 1)
    assert_false(app.online)
    assert_false(app.poll())
    assert_equal(app.seen(), 0)
    assert_equal(app.sent(), head)
    assert_true(app.w.a.replica._doc.store.client_id != _client())
    _press(app, A_UNDO)
    _colors(app, TEAL, DEFAULT_RGB)
    assert_true(bytes_equal(saved.a.replica.update(), app.w.a.replica.update()))
    for action in [SHARE, A_RIGHT, A_UNDO]:
        _press(app, action)
        head += 1
        assert_equal(app.sent(), head)
        _colors(app, TEAL, TEAL if action == A_RIGHT else DEFAULT_RGB)
        mkdir(String("sent-", head))
        _wait(String("seen-", head))


@no_inline
def _peer(svg: String, head: Int) raises:
    create_room(ROOM, svg)
    var app = Live(ROOM, svg, 2)
    _press(app, SHARE)
    assert_equal(app.seen(), 0)
    mkdir(READY)
    _wait(EXITED)
    # The owner has exited and has not yet reopened its own journal.
    assert_true(app.poll())
    assert_equal(app.seen(), head)
    _colors(app, TEAL if head == 2 else DEFAULT_RGB, DEFAULT_RGB)
    assert_false(app.poll())
    var prior = app.w.a.replica.update()
    var revision = app._local._seq
    mkdir(INSPECTED)
    for step in range(1, 4):
        var seq = head + step
        _wait(String("sent-", seq))
        assert_true(app.poll())
        assert_equal(app.seen(), seq)
        assert_false(app.poll())
        _colors(app, TEAL, TEAL if step == 2 else DEFAULT_RGB)
        assert_equal(app.w.a.replica.version(LEFT_WING), String(_client(), "/0"))
        if head == 2 and step == 1:
            assert_true(bytes_equal(prior, app.w.a.replica.update()))
        else:
            revision += 1
        assert_equal(app._local._seq, revision)
        assert_false(app.w.a.undo())
        mkdir(String("seen-", seq))
    print("peer heads", head, "through", app.seen(), "private revisions", revision)


def main() raises:
    var args = argv()
    if len(args) != 4 or (args[2] != BEFORE and args[2] != AFTER):
        raise Error("Run through live_crash.sh in a disposable directory")
    var svg: String
    with open(String(args[3]), "r") as file:
        svg = file.read()
    var head = 1 if args[2] == BEFORE else 2
    if args[1] == PEER:
        _peer(svg, head)
    elif args[1] == WRITER:
        _writer(svg)
    elif args[1] == REOPEN:
        _restart(svg, head)
    else:
        raise Error("Unknown trial role")
