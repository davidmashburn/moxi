"""Binary V1 fixtures for the optional, independent Yjs round trip."""

from std.sys import argv
from replica import DEFAULT_RGB, LEFT_WING, RIGHT_WING, Replica


comptime RED = 0xFF0000
comptime GREEN = 0x00FF00
comptime BLUE = 0x0000FF
comptime EXPORT = "export"
comptime RESUME = "resume"


def _save(replica: Replica, path: String) raises:
    var update = replica.update()
    with open(path, "w") as destination:
        destination.write_bytes(update[:])


def _load(mut replica: Replica, path: String) raises:
    with open(path, "r") as source:
        replica.receive(source.read_bytes())


def _export() raises:
    var a = Replica(1)
    var b = Replica(2)
    a.paint(LEFT_WING, RED)
    b.paint(RIGHT_WING, GREEN)
    _save(a, "left.bin")
    _save(b, "right.bin")

    var delayed = a.update()
    a.receive(b.update())
    b.receive(delayed)
    _save(a, "merged.bin")
    if not a.undo():
        raise Error("Expected to undo the local red fill")
    _save(a, "undo.bin")
    b.receive(a.update())
    b.receive(delayed)
    b.receive(delayed)
    _save(b, "delayed.bin")


def _resume() raises:
    var c = Replica(3)
    _load(c, "delayed.bin")
    _load(c, "js-delta.bin")
    _load(c, "left.bin")
    if c.color(LEFT_WING) != DEFAULT_RGB or c.color(RIGHT_WING) != BLUE:
        raise Error("Mojo did not integrate the Yjs overwrite")
    if c.undo():
        raise Error("An imported paint entered local history")
    c.paint(RIGHT_WING, RED)
    _save(c, "repaint.bin")
    if not c.undo() or c.color(RIGHT_WING) != BLUE:
        raise Error("Local undo did not restore the Yjs color")
    _save(c, "restored.bin")


def main() raises:
    var args = argv()
    if len(args) == 2 and args[1] == EXPORT:
        _export()
    elif len(args) == 2 and args[1] == RESUME:
        _resume()
    else:
        raise Error("Expected export or resume")
