"""One Ink editor's document and local, per-paint undo history."""

from std.collections import List
from ymo.any import any_int
from ymo.doc import Doc, manager, undo as undo_local


comptime DEFAULT_RGB = 0xE69D23
comptime LEFT_WING = 0
comptime RIGHT_WING = 1
comptime _FILLS = "ink.fills"


def _key(target: Int) raises -> String:
    if target == LEFT_WING:
        return "upper-left"
    if target == RIGHT_WING:
        return "upper-right"
    raise Error("Unknown wing")


struct Replica(Movable):
    var _doc: Doc

    def __init__(out self, client: Int) raises:
        self._doc = Doc(client, _FILLS, "map")
        # Each gesture gets its own undo step, independent of the wall clock.
        manager(self._doc, capture_timeout_ms=0)

    def paint(mut self, target: Int, rgb: Int) raises:
        if rgb < 0 or rgb > 0xFFFFFF:
            raise Error("Expected a packed RGB color")
        self._doc.map_set(_key(target), any_int(rgb))

    @no_inline
    def color(self, target: Int) raises -> Int:
        var key = _key(target)
        if not self._doc.map_has(key):
            return DEFAULT_RGB
        return self._doc.map_get(key).number

    @no_inline
    def version(self, target: Int) raises -> String:
        # The public map getter exposes only the color. Use the same lookup
        # as ymo's getter to identify the winning item, even after an undo
        # leaves a tombstone. The final clock survives block coalescing.
        var location = self._doc.store._map_rightmost(_FILLS, _key(target))
        if location.client_index < 0:
            return ""
        var item = self._doc.store._get(location)
        return (
            String(item.client) + "/" + String(item.clock + item.length - 1)
            + ("/deleted" if item.deleted else "")
        )

    def update(self) raises -> List[UInt8]:
        return self._doc.encode_update()

    def state_vector(self) raises -> List[UInt8]:
        return self._doc.encode_state_vector()

    def diff(self, peer_vector: List[UInt8]) raises -> List[UInt8]:
        return self._doc.encode_diff(peer_vector)

    @no_inline
    def sync(mut self, mut peer: Self) raises:
        # Capture both offline heads before either receive. Even equal
        # insertion clocks can hide a deletion, so send both delete sets.
        var to_peer = self.diff(peer.state_vector())
        var to_self = peer.diff(self.state_vector())
        self.receive(to_self)
        peer.receive(to_peer)

    def receive(mut self, update: List[UInt8]) raises:
        self._doc.apply_update(update, "peer")

    @no_inline
    def undo(mut self) raises -> Bool:
        # ymo skips history shadowed by peers. A nonempty stack alone
        # cannot tell the caller whether anything was actually undone.
        var left = self.version(LEFT_WING)
        var right = self.version(RIGHT_WING)
        undo_local(self._doc)
        return left != self.version(LEFT_WING) or right != self.version(RIGHT_WING)
