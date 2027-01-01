"""Test a host holding an Accept event beyond the lifetime of its review."""

from std.testing import assert_equal, assert_true
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark
from ymo.lifecycle import new_guid
from duet import Duet, FIRST, SECOND, SYNC, REFLECT, ACCEPT, APPLY, TEAL, VIOLET, CORAL


@fieldwise_init
struct Held(ImplicitlyCopyable):
    var opening: String
    var policy: Int
    var clock: Int
    var ticket: Int


struct Host(Movable):
    var app: Duet
    var opening: String
    var policy: Int

    @no_inline
    def __init__(out self, x: Float64) raises:
        self.app = Duet()
        self.opening = new_guid()
        self.policy = 0
        self.app.draw(FIRST, Mark([InkVertex(x, 39, 6)], UInt32(TEAL)))
        self.app.act(FIRST, REFLECT, 0)

    def hold(self) raises -> Held:
        ref artist = self.app._artists[FIRST]
        assert_equal(artist.strokes._doc.store.client_id, 11)
        assert_true(artist.ticket > 0)
        return Held(self.opening, self.policy, artist.clock, artist.ticket)

    def change(mut self, enabled: Bool) raises:
        self.app.set_enabled(APPLY, enabled)
        self.policy += 1

    @no_inline
    def deliver(mut self, event: Held, *, opening: Bool = True, policy: Bool = True) raises:
        if (opening and event.opening != self.opening) or (policy and event.policy != self.policy):
            return
        if event.clock == self.app._artists[FIRST].clock:
            self.app.act(FIRST, ACCEPT, event.ticket)  # Duet checks the ticket and source.


@no_inline
def _closed() raises -> Held:
    var old = Host(23)
    assert_equal(old.app.preview(FIRST).points[0].x, Float64(377))
    return old.hold()


@no_inline
def _accepted(app: Duet, artist: Int, count: Int) raises:
    var picture = app.picture(artist)
    assert_equal(len(picture.marks), count)
    assert_equal(Int(picture.marks[count - 1].color), CORAL)
    assert_equal(picture.marks[count - 1].points[0].x, Float64(309))


@no_inline
def _reopen() raises:
    var old = _closed()
    var h = Host(91)
    var now = h.hold()
    assert_true(old.opening != now.opening)
    assert_equal(old.clock, now.clock)
    assert_equal(old.ticket, now.ticket)
    var approvals = h.app._bus.approval_counter
    h.deliver(old)
    assert_equal(h.app.ticket(FIRST), now.ticket)
    assert_equal(h.app._bus.approval_counter, approvals)
    h.deliver(old, opening=False)
    assert_equal(h.app._bus.approval_counter, approvals + 1)
    assert_equal(h.app._bus.last_invocation.capability_name, APPLY)
    _accepted(h.app, FIRST, 2)
    print("Writer 11 clock", old.clock, "ticket", old.ticket, "opening check blocked 377 -> 309")


@no_inline
def _policy(guard: Bool) raises:
    var h = Host(91)
    var prior = h.hold()
    h.change(False)
    assert_equal(h.app.ticket(FIRST), 0)
    # Read and Propose are still enabled. Hold a gesture during the Apply ban.
    h.app.act(FIRST, REFLECT, 0)
    var during = h.hold()
    h.change(True)
    var approvals = h.app._bus.approval_counter
    h.deliver(prior, policy=False)
    assert_equal(h.app.ticket(FIRST), during.ticket)
    h.deliver(during, policy=guard)
    if not guard:
        assert_equal(h.app._bus.approval_counter, approvals + 1)
        _accepted(h.app, FIRST, 2)
        return
    assert_equal(h.app._bus.approval_counter, approvals)
    assert_equal(h.app.ticket(FIRST), during.ticket)
    h.app.act(FIRST, REFLECT, 0)
    var fresh = h.hold()
    assert_true(fresh.ticket > during.ticket)
    h.app.act(FIRST, SYNC, 0)
    h.app.draw(SECOND, Mark([InkVertex(120, 20, 4)], UInt32(VIOLET)))
    approvals = h.app._bus.approval_counter
    h.deliver(fresh)
    h.deliver(fresh)
    assert_equal(h.app._bus.approval_counter, approvals + 1)
    assert_equal(h.app.ticket(FIRST), 0)
    _accepted(h.app, FIRST, 3)
    _accepted(h.app, SECOND, 3)
    print("Policy check blocked delayed Accept. Fresh review survived a peer edit and applied once.")


def main() raises:
    _reopen()
    _policy(False)
    _policy(True)
