"""Single-opening, single-path review. Only the owner can apply an accepted fill."""

from ink_review.session import Editor, APPLIED, DENIED, NO_REQUEST, REPLAY
from ink_review.replica import LEFT_WING
from moxi_vector.studio import Studio
from moxi_vector.stacking import Depth
import recovery
import color_wire
import stack_wire


@fieldwise_init
struct Opening(Movable):
    var serial: Int
    var issued: Int
    var book: Studio
    var log: recovery.Recovery


@fieldwise_init
struct Address(ImplicitlyCopyable, Equatable):
    """Untrusted snapshot displayed by the host. No authority to change the target."""
    var opening: Int
    var review: Int
    var slot: Int
    var curve: Int32
    var revision: UInt64
    var before: UInt32
    var after: UInt32

    def valid(self, drawing: Opening) -> Bool:
        ref book = drawing.book
        if (self.opening != drawing.serial or self.review != drawing.issued
                or self.revision != book.revision or book.active or book.pixel_target >= 0
                or not book.can_touch(self.slot)):
            return False
        ref mark = book.marks[self.slot]
        return (self.curve >= 0 and mark.curve == self.curve and mark.filled
                and mark.color == self.before and not book.path_paint(self.slot).ramp.end)


struct Review(Movable):
    var _editor: Editor
    var _request: Int
    var _pinned: Address
    var _raised: Bool

    def __init__(out self, mut drawing: Opening, slot: Int, candidate: Int) raises:
        # The trusted fixture supplies the initial left-wing mapping once.
        if not drawing.book.can_touch(slot):
            raise Error("Cannot review this path")
        var before = drawing.book.marks[slot].color
        var original = Int(before >> 8)
        var editor = Editor(11)
        if editor.replica.color(LEFT_WING) != original:
            if not editor.paint(LEFT_WING, original):
                raise Error("Cannot seed the review")
        var request = editor.propose(LEFT_WING, candidate)
        if request == NO_REQUEST or candidate == original:
            raise Error("Expected a new fill")
        var after = (UInt32(candidate) << 8) | (before & 255)
        var address = Address(drawing.serial, drawing.issued, slot,
                              drawing.book.marks[slot].curve, drawing.book.revision, before, after)
        if not address.valid(drawing):
            raise Error("Expected an editable solid fill")
        drawing.issued += 1
        address.review = drawing.issued
        self._editor = editor^
        self._request = request
        self._pinned = address
        self._raised = False

    def display(self) -> Address:
        return self._pinned

    def pending(self) -> Bool:
        return self._editor.pending == self._request

    def raise_one(mut self, mut drawing: Opening) raises:
        if self._raised or not self.pending() or not self._pinned.valid(drawing):
            raise Error("Cannot remap this review")
        var slots: List[Int] = [self._pinned.slot]
        var record = stack_wire.encode(slots, Depth.RAISE)
        if not drawing.log.admit(len(record)) or not drawing.book.restack(slots, Depth.RAISE):
            raise Error("Cannot raise the path")
        drawing.log.write(record^)
        if drawing.log.status != recovery.SAVING:
            raise Error("Stack changed in memory but the journal write failed")
        self._raised = True
        self._pinned.slot = slots[0]
        self._pinned.revision = drawing.book.revision
        if not self._pinned.valid(drawing):
            raise Error("Restack lost the reviewed curve")

    def apply(mut self, mut drawing: Opening, shown: Address, confirmed: Bool) raises -> Bool:
        # A rejected view cannot consume the real request or choose its destination.
        if (not self.pending() or shown != self._pinned or not self._pinned.valid(drawing)
                or self._editor.target != LEFT_WING or self._editor.observed != Int(shown.before >> 8)
                or self._editor.suggested != Int(shown.after >> 8)
                or (shown.after & 255) != (shown.before & 255)):
            return False
        if not confirmed:
            if self._editor.accept(self._request, False) != DENIED:
                raise Error("Unconfirmed approval")
            return False
        var slots: List[Int] = [self._pinned.slot]
        var record = color_wire.encode_colors(slots, self._pinned.after, drawing.book.current_layer)
        if not drawing.log.admit(len(record)) or self._editor.stale():
            return False
        if self._editor.accept(self._request, True) != APPLIED:
            return False
        var rgb = self._editor.replica.color(LEFT_WING)
        if rgb != Int(self._pinned.after >> 8) or self._editor.accept(self._request, True) != REPLAY:
            raise Error("Unexpected approval result")
        if not drawing.log.recolor(drawing.book, slots, self._pinned.after):
            raise Error("Replica accepted but the drawing did not change")
        if drawing.log.status != recovery.SAVING:
            raise Error("Fill changed in memory but the journal write failed")
        if drawing.book.path_paint(self._pinned.slot).color != self._pinned.after:
            raise Error("Unexpected fill or alpha")
        return True
