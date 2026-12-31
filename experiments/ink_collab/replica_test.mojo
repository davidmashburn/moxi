"""Headless delivery, conflict, and local undo checks for Ink."""

from ymo.binary import bytes_equal
from replica import Replica, LEFT_WING, RIGHT_WING, DEFAULT_RGB

comptime RED = 0xFF0000
comptime BLUE = 0x0000FF
comptime GREEN = 0x00FF00


def _same(a: Replica, b: Replica) raises:
    for target in range(LEFT_WING, RIGHT_WING + 1):
        if a.color(target) != b.color(target) or a.version(target) != b.version(target):
            raise Error("Peers disagree on a wing or its version")


def _exchange(mut a: Replica, mut b: Replica) raises:
    a.sync(b)
    _same(a, b)


def _independent() raises:
    var a = Replica(1)
    var b = Replica(2)
    var initial = a.version(LEFT_WING)
    if a.color(LEFT_WING) != DEFAULT_RGB or b.color(RIGHT_WING) != DEFAULT_RGB:
        raise Error("Unexpected initial colors")
    a.paint(LEFT_WING, RED)
    var red = a.version(LEFT_WING)
    var delayed = a.update()
    b.paint(RIGHT_WING, GREEN)
    _exchange(a, b)
    if a.version(LEFT_WING) != red or a.color(RIGHT_WING) != GREEN or b.color(LEFT_WING) != RED:
        raise Error("Independent edits should commute")
    if not a.undo() or a.color(LEFT_WING) != DEFAULT_RGB or a.color(RIGHT_WING) != GREEN:
        raise Error("Undo should leave the peer's other wing alone")
    if a.version(LEFT_WING) == red or a.version(LEFT_WING) == initial:
        raise Error("A delete-only undo needs a distinct version")
    b.receive(a.update())
    b.receive(delayed)
    b.receive(delayed)
    _same(a, b)
    if a.undo() or not b.undo():
        raise Error("Undo history must stay local")
    _exchange(a, b)


def _incremental_replay() raises:
    var a = Replica(1)
    var b = Replica(2)
    a.paint(LEFT_WING, RED)
    _exchange(a, b)
    a.paint(RIGHT_WING, BLUE)
    var paint = a.diff(b.state_vector())
    if len(paint) >= len(a.update()):
        raise Error("Expected the diff to omit the shared paint")
    b.receive(paint)
    b.receive(paint)
    _same(a, b)
    if not a.undo() or a.color(RIGHT_WING) != DEFAULT_RGB:
        raise Error("Expected a deletion-only undo")
    if not bytes_equal(a.state_vector(), b.state_vector()):
        raise Error("A deletion should not advance insertion clocks")
    var deletion = a.diff(b.state_vector())
    _exchange(a, b)
    b.receive(deletion)
    b.receive(paint)
    _same(a, b)
    if b.undo():
        raise Error("Incremental replay leaked into local undo")


def _conflict() raises:
    var a = Replica(1)
    var b = Replica(2)
    a.paint(LEFT_WING, RED)
    b.paint(LEFT_WING, BLUE)
    _exchange(a, b)
    if a.color(LEFT_WING) != BLUE or a.undo():
        raise Error("Losing concurrent write must not undo the winner")
    _exchange(a, b)
    if b.color(LEFT_WING) != BLUE:
        raise Error("Concurrent winner was overwritten")


def _aba() raises:
    var a = Replica(1)
    var b = Replica(2)
    a.paint(LEFT_WING, RED)
    var original = a.version(LEFT_WING)
    b.receive(a.update())
    b.paint(LEFT_WING, BLUE)
    var delayed = b.update()
    b.paint(LEFT_WING, RED)
    a.receive(b.update())
    a.receive(delayed)
    _same(a, b)
    if a.color(LEFT_WING) != RED or a.version(LEFT_WING) == original or a.undo():
        raise Error("An equal-color peer overwrite still invalidates the original edit")
    if not b.undo() or b.color(LEFT_WING) != BLUE:
        raise Error("Paint gestures must undo one at a time")
    if not b.undo() or b.color(LEFT_WING) != RED or b.undo():
        raise Error("Undo should restore the previous peer color")
    _exchange(a, b)


def _shadowed() raises:
    var a = Replica(1)
    var b = Replica(2)
    a.paint(RIGHT_WING, GREEN)
    a.paint(LEFT_WING, BLUE)
    b.receive(a.update())
    var blue = b.version(LEFT_WING)
    b.paint(LEFT_WING, BLUE)
    if b.version(LEFT_WING) == blue:
        raise Error("A same-color write needs its own identity")
    _exchange(a, b)
    if not a.undo() or a.color(RIGHT_WING) != DEFAULT_RGB:
        raise Error("Undo should skip a shadowed entry and find the next local paint")
    if a.version(LEFT_WING) != b.version(LEFT_WING) or a.undo():
        raise Error("Undo must preserve a same-color peer write")
    _exchange(a, b)


def main() raises:
    _independent()
    _incremental_replay()
    _conflict()
    _aba()
    _shadowed()
    print("Ink replica checks passed")
