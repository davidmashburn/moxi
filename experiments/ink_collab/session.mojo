"""One trusted host per artist. Only an immutable suggestion ID escapes review."""

from policy import Policy
from replica import Replica, LEFT_WING, RIGHT_WING

comptime NO_REQUEST = 0
comptime DENIED = 1
comptime APPLIED = 2
comptime STALE = 3
comptime REPLAY = 4


struct Editor(Movable):
    var replica: Replica
    var _policy: Policy
    var _next: Int
    var pending: Int
    var target: Int
    var observed: Int
    var suggested: Int
    var _basis: String
    var _last_accepted: Int

    def __init__(out self, client: Int) raises:
        self.replica = Replica(client)
        self._policy = Policy()
        self._next = 1
        self.pending = NO_REQUEST
        self.target = LEFT_WING
        self.observed = 0
        self.suggested = 0
        self._basis = ""
        self._last_accepted = NO_REQUEST

    def paint(mut self, wing: Int, rgb: Int, *, agent: Bool = False) raises -> Bool:
        if not self._policy.allow_paint(wing, rgb, agent):
            return False
        self.replica.paint(wing, rgb)
        return True

    def propose(mut self, wing: Int, rgb: Int) raises -> Int:
        # A scripted swatch depends only on the proposed wing. The host
        # observes it synchronously before handing out the review handle.
        if self.pending or not self._policy.allow_proposal(wing, rgb):
            return NO_REQUEST
        self.observed = self.replica.color(wing)
        self._basis = self.replica.version(wing)
        self.target = wing
        self.suggested = rgb
        self.pending = self._next
        self._next += 1
        return self.pending

    def reject(mut self, request: Int) -> Bool:
        if request == NO_REQUEST or request != self.pending:
            return False
        self.pending = NO_REQUEST
        return True

    def stale(self) raises -> Bool:
        return self.pending != NO_REQUEST and self.replica.version(self.target) != self._basis

    def accept(mut self, request: Int, approved: Bool) raises -> Int:
        if request == NO_REQUEST:
            return DENIED
        if request == self._last_accepted:
            return REPLAY
        if request != self.pending or not self._policy.allow_accept(
            self.target, self.suggested, approved
        ):
            return DENIED
        if self.stale():
            self.pending = NO_REQUEST
            return STALE
        self.replica.paint(self.target, self.suggested)
        self.pending = NO_REQUEST
        self._last_accepted = request
        return APPLIED

    def undo(mut self) raises -> Bool:
        return self._policy.allow_undo() and self.replica.undo()


def exchange(mut a: Editor, mut b: Editor) raises:
    # Capture both offline states before applying either update.
    var first = a.replica.update()
    var second = b.replica.update()
    a.replica.receive(second)
    b.replica.receive(first)
    for wing in range(LEFT_WING, RIGHT_WING + 1):
        if (a.replica.color(wing) != b.replica.color(wing)
                or a.replica.version(wing) != b.replica.version(wing)):
            raise Error("The two editors disagree after exchange")
