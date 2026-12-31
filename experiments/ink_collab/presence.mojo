"""Single-remote Ink presence trial with a simulated receiver clock."""

from ymo.binary import bytes_equal
from replica import Replica, LEFT_WING, RIGHT_WING

comptime WINDOW_MS = 1000
comptime TEAL = 0x127F83
comptime VIOLET = 0x8346BA


@fieldwise_init
struct Point(ImplicitlyCopyable):
    var x: Int
    var y: Int


@fieldwise_init
struct Preview(ImplicitlyCopyable):
    var generation: Int
    var sequence: Int
    var cursor: Point
    var selected: Int
    # At most one tentative segment, from this anchor to the cursor.
    var anchor: Optional[Point]


struct Presence:
    var _generation: Int
    var _deadline: Int
    var _latest: Optional[Preview]

    def __init__(out self):
        self._generation = 0
        self._deadline = 0
        self._latest = None

    def grant(mut self, generation: Int, now_ms: Int) raises:
        """Only the receiver's host may open or replace the window."""
        if generation <= self._generation:
            raise Error("A fresh presence generation is required")
        self._generation = generation
        self._deadline = now_ms + WINDOW_MS
        self._latest = None

    def read(mut self, now_ms: Int) -> Optional[Preview]:
        if now_ms >= self._deadline:
            self._latest = None
        return self._latest

    def receive(mut self, packet: Preview, now_ms: Int) -> Bool:
        var current = self.read(now_ms)
        if now_ms >= self._deadline or packet.generation != self._generation:
            return False
        if current and packet.sequence <= current.value().sequence:
            return False
        self._latest = packet
        return True


struct LocalView:
    var art: Replica
    var remote: Presence
    var selected: Int
    var palette_focused: Bool

    def __init__(out self) raises:
        self.art = Replica(1)
        self.remote = Presence()
        self.selected = LEFT_WING
        self.palette_focused = True

    def check_local(self) raises:
        if self.selected != LEFT_WING or not self.palette_focused:
            raise Error("Remote state took local selection or focus")


def check_expiry(mut remote: Presence) raises:
    var stroke = Preview(1, 2, Point(30, 40), RIGHT_WING, Point(10, 20))
    var early = Preview(1, 1, Point(10, 20), LEFT_WING, None)
    var delayed = Preview(1, 3, Point(35, 45), RIGHT_WING, Point(10, 20))
    remote.grant(1, 0)
    if not remote.receive(stroke, 40) or remote.receive(early, 50):
        raise Error("Out-of-order cursor replaced the tentative stroke")
    if remote.receive(stroke, WINDOW_MS - 1):
        raise Error("Duplicate preview accepted")
    var visible = remote.read(WINDOW_MS - 1).value()
    if visible.cursor.x != 30 or visible.anchor.value().y != 20 or visible.selected != RIGHT_WING:
        raise Error("Latest remote cursor, segment or selection lost")
    if remote.read(WINDOW_MS) or remote.receive(delayed, WINDOW_MS + 1):
        raise Error("A previously unseen packet resurrected expired presence")
    if remote.receive(stroke, WINDOW_MS + 2) or remote.read(WINDOW_MS + 3):
        raise Error("An expired duplicate reopened the window")
    # A packet cannot open a new window even with a higher generation.
    var fresh = Preview(2, 1, Point(80, 90), RIGHT_WING, None)
    if remote.receive(fresh, WINDOW_MS + 4):
        raise Error("Unexpected self-admission")
    remote.grant(2, WINDOW_MS + 5)
    if not remote.receive(fresh, WINDOW_MS + 6) or remote.receive(delayed, WINDOW_MS + 7):
        raise Error("Restart did not isolate old sequence numbers")
    var cursor = remote.read(WINDOW_MS + 8).value()
    if cursor.cursor.x != 80 or cursor.anchor:
        raise Error("Restart leaked a tentative segment")


def main() raises:
    var local = LocalView()
    local.art.paint(LEFT_WING, TEAL)
    var before = local.art.update()
    check_expiry(local.remote)
    local.check_local()
    if not bytes_equal(before, local.art.update()):
        raise Error("Presence changed document bytes")

    # The restarted artist commits a paint, but the network delivers it
    # only after that artist's tentative segment has expired.
    var peer = Replica(3)
    peer.receive(before)
    var preview = Preview(2, 2, Point(95, 123), RIGHT_WING, Point(80, 90))
    if not local.remote.receive(preview, WINDOW_MS + 10):
        raise Error("Expected the new artist's preview")
    peer.paint(RIGHT_WING, VIOLET)
    var final_paint = peer.diff(local.art.state_vector())
    var late = WINDOW_MS * 2 + 10
    if local.remote.receive(preview, late) or local.remote.read(late):
        raise Error("A late receive must expire the overlay even without a timer tick")
    if not bytes_equal(before, local.art.update()):
        raise Error("Tentative paint leaked into committed art")
    local.art.receive(final_paint)
    local.art.receive(final_paint)
    if local.art.color(RIGHT_WING) != VIOLET or local.art.color(LEFT_WING) != TEAL:
        raise Error("Expired presence blocked a committed paint")
    local.check_local()
    if not local.art.undo() or local.art.undo() or local.art.color(RIGHT_WING) != VIOLET:
        raise Error("Presence or remote paint entered local undo")
    print("Presence checks passed: order, duplicate, expiry, restart, local view and late paint")
