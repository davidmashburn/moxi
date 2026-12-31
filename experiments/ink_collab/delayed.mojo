"""Run a deterministic delay between reading a palette and publishing a proposal."""

from std.collections import List
from std.testing import assert_equal, assert_false, assert_true
from ymo.binary import bytes_equal
from session import Editor, exchange, APPLIED, DENIED, STALE, NO_REQUEST
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB

comptime TEAL = 0x168A88
comptime IRIS = 0x8657CD
comptime TTL = 10
comptime IDLE = ""


@fieldwise_init
struct Query(Movable):
    var handle: String
    var colors: List[Int]


def script(colors: List[Int]) -> Int:
    # Complement one wing or combine both. No editor or policy access.
    if len(colors) == 1:
        return 0xFFFFFF ^ colors[0]
    return colors[0] ^ colors[1]


def other(wing: Int) -> Int:
    return RIGHT_WING if wing == LEFT_WING else LEFT_WING


struct Host(Movable):
    """A serialized host. Only a Query and a returned handle + RGB cross the boundary."""

    var _editor: Editor
    var _epoch: Int
    var _serial: Int
    var _clock: Int
    var _sent: Int
    var _active: String
    var _at_dispatch: Int
    var _owned: Int
    var _target: Int
    var _paired: Bool
    var _basis: String
    var _other_basis: String

    def __init__(out self, client: Int, epoch: Int) raises:
        self._editor = Editor(client)
        self._epoch = epoch  # Unique per opening, separate from ymo client IDs.
        self._serial = 0
        self._clock = 0
        self._sent = 0
        self._active = IDLE
        self._at_dispatch = NO_REQUEST
        self._owned = NO_REQUEST
        self._target = LEFT_WING
        self._paired = False
        self._basis = ""
        self._other_basis = ""

    def _detach(mut self):
        self._active = IDLE
        self._owned = NO_REQUEST

    def _check_owner(mut self):
        # Another UI path can replace a published review, or open and
        # dismiss its own review while this job is still waiting.
        if self._active != IDLE and (
            self._editor.pending != self._owned
            or (self._owned == NO_REQUEST and self._editor._next != self._at_dispatch)
        ):
            self._detach()

    def cancel(mut self, handle: String) -> Bool:
        self._check_owner()
        if handle == IDLE or handle != self._active:
            return False
        var owned = self._owned
        self._detach()
        return owned == NO_REQUEST or self._editor.reject(owned)

    def _advance(mut self, now: Int) raises:
        # Trusted event-loop time. It never comes from the reply.
        if now < self._clock:
            raise Error("Host clock regressed")
        self._clock = now
        self._check_owner()
        if self._active != IDLE and now - self._sent >= TTL:
            var expired = self._active
            _ = self.cancel(expired)

    def start(mut self, target: Int, paired: Bool, *, now: Int) raises -> Query:
        self._advance(now)
        if self._active != IDLE or self._editor.pending != NO_REQUEST:
            return Query(String(IDLE), List[Int]())
        # Capture this trusted read set before there is any worker callback.
        var colors = List[Int]()
        self._target = target
        self._paired = paired
        self._basis = self._editor.replica.version(target)
        colors.append(self._editor.replica.color(target))
        if paired:
            self._other_basis = self._editor.replica.version(other(target))
            colors.append(self._editor.replica.color(other(target)))
        self._serial += 1
        self._active = String(self._epoch, "/", self._serial)
        self._sent = now
        self._at_dispatch = self._editor._next
        return Query(self._active, colors^)

    def reply(mut self, handle: String, rgb: Int, *, now: Int) raises -> Bool:
        self._advance(now)
        if handle == IDLE or handle != self._active or self._editor.pending != NO_REQUEST:
            return False
        # Consume the first matching reply even when invalid. No suspension
        # is allowed between these version checks and Editor.propose.
        self._active = IDLE
        if self._editor.replica.version(self._target) != self._basis:
            return False
        if self._paired and self._editor.replica.version(other(self._target)) != self._other_basis:
            return False
        self._owned = self._editor.propose(self._target, rgb, paired=self._paired)
        if self._owned == NO_REQUEST:
            return False
        self._active = handle
        return True

    def review(mut self, handle: String, approved: Bool, *, now: Int) raises -> Int:
        self._advance(now)
        if handle == IDLE or handle != self._active or self._owned == NO_REQUEST:
            return DENIED
        var outcome = self._editor.accept(self._owned, approved)
        self._check_owner()
        return outcome


def reproduce() raises:
    var e = Editor(1)
    var read: List[Int] = [e.replica.color(LEFT_WING), e.replica.color(RIGHT_WING)]
    assert_true(e.paint(RIGHT_WING, TEAL))
    var latest: List[Int] = [e.replica.color(LEFT_WING), e.replica.color(RIGHT_WING)]
    assert_true(script(read) != script(latest))
    var id = e.propose(LEFT_WING, script(read), paired=True)
    assert_false(e.stale())
    assert_equal(e.accept(id, True), APPLIED)
    assert_equal(e.replica.color(LEFT_WING), script(read))
    print("Reproduced stale result rebound to the newer palette")


def changed(paired: Bool, after: Bool, aba: Bool) raises:
    var h = Host(1, 100)
    var peer = Editor(2)
    var q = h.start(RIGHT_WING, paired, now=0)
    assert_equal(len(q.colors), 2 if paired else 1)
    var answer = script(q.colors)
    if after:
        assert_true(h.reply(q.handle, answer, now=1))
    var edited = LEFT_WING if paired else RIGHT_WING
    assert_true(peer.paint(edited, TEAL))
    if aba:
        assert_true(peer.paint(edited, DEFAULT_RGB))
    exchange(h._editor, peer)
    if aba:
        assert_equal(h._editor.replica.color(edited), DEFAULT_RGB)
    var before = h._editor.replica.update()
    if after:
        assert_equal(h.review(q.handle, True, now=2), STALE)
    else:
        assert_false(h.reply(q.handle, answer, now=2))
    assert_equal(h._editor.pending, NO_REQUEST)
    assert_false(h.reply(q.handle, answer, now=3))
    assert_equal(h.review(q.handle, True, now=4), DENIED)
    assert_true(bytes_equal(before, h._editor.replica.update()))


def unrelated() raises:
    var h = Host(1, 101)
    var q = h.start(LEFT_WING, False, now=0)
    assert_true(q.colors == [DEFAULT_RGB])
    assert_true(h._editor.paint(RIGHT_WING, TEAL))
    var before = h._editor.replica.update()
    var rgb = script(q.colors)
    assert_true(h.reply(q.handle, rgb, now=1))
    assert_false(h.reply(q.handle, IRIS, now=1))
    assert_equal(h.review(q.handle, False, now=2), DENIED)
    assert_true(bytes_equal(before, h._editor.replica.update()))
    assert_true(h._editor.paint(RIGHT_WING, IRIS))
    assert_equal(h.review(q.handle, True, now=3), APPLIED)
    assert_equal(h._editor.replica.color(LEFT_WING), rgb)
    assert_equal(h._editor.replica.color(RIGHT_WING), IRIS)
    assert_equal(h.review(q.handle, True, now=3), DENIED)
    assert_false(h.reply(q.handle, TEAL, now=4))
    assert_true(h._editor.undo())
    assert_equal(h._editor.replica.color(LEFT_WING), DEFAULT_RGB)


def lifecycle() raises:
    var h = Host(1, 102)
    var seed = h._editor.replica.update()
    var old = h.start(LEFT_WING, True, now=0)
    var busy = h.start(RIGHT_WING, False, now=1)
    assert_equal(busy.handle, String(IDLE))
    assert_equal(len(busy.colors), 0)
    assert_false(h.reply(busy.handle, IRIS, now=1))
    assert_false(h.reply("wrong", IRIS, now=1))
    assert_true(h.cancel(old.handle))
    assert_false(h.reply(old.handle, IRIS, now=1))
    var next = h.start(RIGHT_WING, True, now=2)
    assert_false(h.reply(old.handle, IRIS, now=3))
    assert_false(h.cancel(old.handle))
    assert_true(h.reply(next.handle, TEAL, now=3))
    assert_equal(h.review(old.handle, True, now=4), DENIED)
    assert_equal(h.start(LEFT_WING, False, now=4).handle, String(IDLE))
    assert_true(h.cancel(next.handle))
    assert_equal(h.review(next.handle, True, now=4), DENIED)
    for invalid in [-1, 0x1000000]:
        var bad = h.start(LEFT_WING, False, now=5)
        assert_false(h.reply(bad.handle, invalid, now=5))
        assert_false(h.reply(bad.handle, TEAL, now=5))
        assert_equal(h._editor.pending, NO_REQUEST)
    var late = h.start(LEFT_WING, False, now=6)
    assert_false(h.reply(late.handle, TEAL, now=6 + TTL))
    var fresh = h.start(LEFT_WING, False, now=6 + TTL)
    assert_true(h.reply(fresh.handle, TEAL, now=6 + TTL * 2 - 1))
    assert_equal(h.review(fresh.handle, True, now=6 + TTL * 2), DENIED)
    assert_equal(h._editor.pending, NO_REQUEST)
    assert_true(bytes_equal(seed, h._editor.replica.update()))
    assert_false(h._editor.undo())


@no_inline
def replacement(published: Bool) raises:
    # Whichever event is first must leave the other UI's review intact.
    comptime CANCEL = 0
    comptime EXPIRE = 1
    comptime DELIVER = 2
    comptime APPROVE = 3
    for event in [CANCEL, EXPIRE, DELIVER, APPROVE]:
        var h = Host(1, 105 + 4 * Int(published) + event)
        var q = h.start(RIGHT_WING, False, now=0)
        if published:
            assert_true(h.reply(q.handle, script(q.colors), now=1))
        var prior = h._editor.pending
        var fresh = h._editor.propose(LEFT_WING, TEAL, replacing=prior)
        assert_true(fresh != NO_REQUEST and fresh != prior)
        var before = h._editor.replica.update()
        if event == CANCEL:
            assert_false(h.cancel(q.handle))
        elif event == EXPIRE:
            h._advance(TTL)
        elif event == DELIVER:
            assert_false(h.reply(q.handle, IRIS, now=2))
        else:
            assert_equal(h.review(q.handle, True, now=2), DENIED)
        assert_equal(h._active, String(IDLE))
        assert_equal(h._editor.pending, fresh)
        assert_true(bytes_equal(before, h._editor.replica.update()))
        assert_equal(h._editor.accept(fresh, True), APPLIED)
        assert_equal(h._editor.replica.color(LEFT_WING), TEAL)


def dismissed_while_waiting() raises:
    var h = Host(1, 113)
    var q = h.start(RIGHT_WING, False, now=0)
    var fresh = h._editor.propose(LEFT_WING, TEAL)
    assert_true(h._editor.reject(fresh))
    assert_false(h.reply(q.handle, IRIS, now=1))
    assert_equal(h._editor.pending, NO_REQUEST)
    assert_true(h.start(RIGHT_WING, False, now=2).handle != IDLE)


def reopen() raises:
    var h = Host(1, 103)
    assert_true(h._editor.paint(LEFT_WING, IRIS))
    var first = h.start(RIGHT_WING, True, now=0)
    assert_true(h.reply(first.handle, TEAL, now=1))
    var copy = Host(2, 104)
    copy._editor.replica.receive(h._editor.replica.update())
    var current = copy.start(RIGHT_WING, True, now=0)
    assert_true(current.colors == [DEFAULT_RGB, IRIS])
    assert_equal(current.colors, first.colors)
    assert_false(copy.reply(first.handle, TEAL, now=1))
    assert_true(copy.reply(current.handle, script(current.colors), now=1))
    assert_equal(copy._editor.pending, h._editor.pending)
    assert_equal(copy.review(first.handle, True, now=2), DENIED)
    assert_equal(copy.review(current.handle, True, now=2), APPLIED)
    assert_equal(copy._editor.replica.color(RIGHT_WING), script(current.colors))


def main() raises:
    reproduce()
    for paired in [False, True]:
        for after in [False, True]:
            for aba in [False, True]:
                changed(paired, after, aba)
    unrelated()
    lifecycle()
    reopen()
    replacement(False)
    replacement(True)
    dismissed_while_waiting()
    print("PASS delayed replies, eight dependency cases, unrelated edits, approval, lifecycle, reopen and shared review ownership")
