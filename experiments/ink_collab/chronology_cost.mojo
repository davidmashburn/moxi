"""Do we need a new ymo history for every paint, or just at each move?"""

from std.testing import assert_equal, assert_true, assert_false
from std.time import perf_counter_ns
from ymo.any import any_int
from ymo.doc import select_undo_manager, clear_undo, undo, redo, transact, map_set_edit
from ink_review.replica import Replica, LEFT_WING, RIGHT_WING, DEFAULT_RGB, _key
from chronology import Timeline, MOVE, TEAL, IRIS

comptime SHARED = 0
comptime COMMAND = 1
comptime RUN = 2
comptime HISTORY_STEPS = 17


struct Trial:
    var t: Timeline
    var policy: Int
    var first: String

    def __init__(out self, policy: Int) raises:
        self.t = Timeline()
        self.policy = policy
        self.first = String()

    def _branch(mut self) raises:
        # A reused manager must not expose an abandoned redo, including
        # when only a Studio move caused the branch.
        var last = String()
        for name in self.t.future:
            if name != MOVE and name != last:
                select_undo_manager(self.t.fills._doc, name)
                clear_undo(self.t.fills._doc, undo_stack=False)
                last = name
        self.t.future.clear()

    def move(mut self) raises:
        self._branch()
        self.t.move()

    def paint(mut self, wing: Int, rgb: Int) raises:
        self._branch()
        var name = String()
        if self.policy == SHARED:
            name = self.first
        elif self.policy == RUN and len(self.t.past):
            var top = self.t.past[len(self.t.past) - 1]
            if top != MOVE:
                name = top
        if not name:
            self.t.paint(wing, rgb)
            if not self.first:
                self.first = self.t.past[len(self.t.past) - 1]
            return
        # Capture timeout remains zero. The origin selects a manager, not
        # a merged gesture. One timeline entry still represents one paint.
        _ = transact(self.t.fills._doc, [map_set_edit(_key(wing), any_int(rgb))], name)
        self.t.past.append(name)

    def step(mut self, forward: Bool = False) raises -> Bool:
        ref t = self.t
        while (len(t.future) if forward else len(t.past)):
            var name = t.future.pop() if forward else t.past.pop()
            if name == MOVE:
                var before = t.geometry.cursor
                if forward:
                    t.geometry.redo()
                else:
                    t.geometry.undo()
                assert_equal(t.geometry.cursor, before + (1 if forward else -1))
            else:
                ref doc = t.fills._doc
                select_undo_manager(doc, name)
                # A partial undo can leave the opposite stack nonempty even
                # if ymo just skipped every remaining paint in this run.
                if forward:
                    var count = len(doc.undo.undo_stack)
                    redo(doc)
                    if len(doc.undo.undo_stack) == count:
                        continue
                else:
                    var count = len(doc.undo.redo_stack)
                    undo(doc)
                    if len(doc.undo.redo_stack) == count:
                        continue
            if forward:
                t.past.append(name)
            else:
                t.future.append(name)
            return True
        return False


def _shadow(policy: Int) raises:
    var a = Trial(policy)
    a.paint(RIGHT_WING, TEAL)
    a.move()
    a.paint(LEFT_WING, IRIS)
    a.paint(RIGHT_WING, IRIS)
    assert_true(a.step())
    # The run already has one redo. Its remaining paint now loses to B.
    var b = Replica(2)
    b.receive(a.t.fills.update())
    b.paint(LEFT_WING, IRIS)
    a.t.fills.receive(b.update())
    a.t.fills.receive(b.update())
    a.t.check(IRIS, TEAL, True)
    assert_true(a.step())
    if policy == SHARED:
        a.t.check(IRIS, DEFAULT_RGB, True)
        return
    a.t.check(IRIS, TEAL, False)
    assert_true(a.step())
    assert_false(a.step())
    a.t.check(IRIS, DEFAULT_RGB, False)
    assert_true(a.step(True))
    a.t.check(IRIS, TEAL, False)
    assert_true(a.step(True))
    a.t.check(IRIS, TEAL, True)
    assert_true(a.step(True))
    assert_false(a.step(True))
    a.t.check(IRIS, IRIS, True)
    assert_equal(a.t.fills.version(LEFT_WING), b.version(LEFT_WING))


def _branch(policy: Int) raises:
    var a = Trial(policy)
    a.paint(LEFT_WING, TEAL)
    a.paint(RIGHT_WING, IRIS)
    assert_true(a.step())
    a.move()
    assert_true(a.step())
    assert_true(a.step())
    assert_true(a.step(True))
    assert_true(a.step(True))
    assert_false(a.step(True))
    a.t.check(TEAL, DEFAULT_RGB, True)
    a.paint(LEFT_WING, IRIS)
    a.paint(RIGHT_WING, TEAL)
    assert_true(a.step())
    a.paint(RIGHT_WING, IRIS)
    assert_false(a.step(True))
    a.t.check(IRIS, IRIS, True)
    assert_true(a.step())
    assert_true(a.step())
    a.t.check(TEAL, DEFAULT_RGB, True)
    var b = Replica(2)
    b.receive(a.t.fills.update())
    b.paint(LEFT_WING, TEAL)
    a.t.fills.receive(b.update())
    # Skip the shadowed left redo. The replacement right paint survives.
    assert_true(a.step(True))
    assert_false(a.step(True))
    a.t.check(TEAL, IRIS, True)
    assert_equal(a.t.fills.version(LEFT_WING), b.version(LEFT_WING))


@no_inline
def _measure(policy: Int, n: Int, stride: Int) raises:
    var a = Trial(policy)
    var start = perf_counter_ns()
    for i in range(n):
        if i and i % stride == 0:
            a.move()
        a.paint(LEFT_WING if i % 2 == 0 else RIGHT_WING, TEAL if i % 4 < 2 else IRIS)
    var written = perf_counter_ns()
    for _ in range(HISTORY_STEPS):
        assert_true(a.step())
    var back = perf_counter_ns()
    assert_equal(a.t.geometry.cursor, n // stride - 1 - HISTORY_STEPS // (stride + 1))
    for _ in range(HISTORY_STEPS):
        assert_true(a.step(True))
    var again = perf_counter_ns()
    assert_equal(a.t.geometry.cursor, n // stride - 1)
    for wing in [LEFT_WING, RIGHT_WING]:
        assert_equal(a.t.fills.color(wing), IRIS)
    for _ in range(4):
        assert_true(a.step())
    a.paint(LEFT_WING, TEAL)
    assert_false(a.step(True))
    var branch = perf_counter_ns()
    var count = a.t.serial
    assert_equal(count, 1 if policy == SHARED else (n + 1 if policy == COMMAND else n // stride))
    # Replica also creates one default manager, unused in every policy.
    assert_equal(len(a.t.fills._doc._undo_slots), count + 1)
    print("time", policy, n, stride, count, written - start, back - written, again - back, branch - again)


def main() raises:
    for policy in [SHARED, COMMAND, RUN]:
        _shadow(policy)
        _branch(policy)
    print("PASS shared manager crossed move, per-paint and run histories respected it")
    print("PASS partial undo, move and paint branches, peer overwrite during redo")
    for n in [32, 128, 512]:
        for repeat in range(3):
            for i in range(3):
                _measure((i + repeat) % 3, n, 16)
            if n == 512:
                _measure(RUN, n, 1)
                _measure(RUN, n, n)
