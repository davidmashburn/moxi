"""Trusted, synchronous grant in one local artist window. No stored consent."""

from moxi import (
    CALLER_SYSTEM, CALLER_UI, CAPABILITY_OK, SIDE_EFFECT_NETWORK,
    CapabilityBus, CapabilityDescriptor, CapabilityInvocation,
)
from ymo.lifecycle import new_guid
from mailbox import Mailbox


comptime START = "ink.sharing.start"
comptime PUBLISH = "ink.sharing.publish"
comptime STOPPED = "Saved locally. Sharing stopped. Choose Share to send again."


@fieldwise_init
struct Scope(ImplicitlyCopyable, Equatable):
    var opening: String
    var mine: Int
    var other: Int
    var member: Int
    var generation: Int
    var policy: Int


@fieldwise_init
struct Intent(ImplicitlyCopyable, Equatable):
    var scope: Scope
    var private_head: Int


struct Grant(Movable):
    var _bus: CapabilityBus
    var _opening: String
    var _revision: Int
    var _active: Optional[Scope]
    var _enabled: Bool
    var _attempt: Int

    @no_inline
    def __init__(out self) raises:
        self._bus = CapabilityBus()
        self._opening = new_guid()
        self._revision = 0
        self._active = None
        self._enabled = True
        self._attempt = 0
        if not self._bus.register(CapabilityDescriptor(
            START, "Share this history and future edits", SIDE_EFFECT_NETWORK,
            requires_approval=True,
        )):
            raise Error("Cannot register Share")
        if not self._bus.register(CapabilityDescriptor(
            PUBLISH, "Send one snapshot under an active grant", SIDE_EFFECT_NETWORK,
        )):
            raise Error("Cannot register publication")

    @no_inline
    def scope(self, box: Mailbox, member: Int, generation: Int) -> Scope:
        return Scope(self._opening, box._mine, box._other, member, generation, self._revision)

    @no_inline
    def cancel(mut self):
        # Also invalidate queued Share clicks when already paused.
        self._revision += 1
        self._active = None
        self._bus.clear_approval()

    @no_inline
    def set_enabled(mut self, enabled: Bool) raises:
        # All permission transitions pass here, including disable/enable
        # pairs between consecutive edits on the same event loop.
        if self._enabled != enabled:
            self.cancel()
            self._enabled = enabled
            if not self._bus.set_enabled(PUBLISH, enabled):
                raise Error("Missing publication capability")

    @no_inline
    def start(mut self, shown: Intent, current: Intent, confirmed: Bool) -> Bool:
        if not self._enabled or shown != current or current.scope.opening != self._opening:
            return False
        self._attempt += 1
        var click = CapabilityInvocation(String("share-", self._attempt), START, CALLER_UI, "{}")
        if confirmed:
            # Only the simulated explicit Share gesture reaches this branch.
            click.set_approval(self._bus.issue_approval(click, "ink-ui"))
        var status = self._bus.authorize(click).status
        self._bus.clear_approval()
        if status != CAPABILITY_OK:
            return False
        var active = current.scope
        active.generation += 1  # Live advances before the initial publication.
        self._active = active
        return True

    @no_inline
    def allows(mut self, box: Mailbox, member: Int, generation: Int) -> Bool:
        var current = self.scope(box, member, generation)
        self._attempt += 1
        var send = CapabilityInvocation(String("snapshot-", self._attempt), PUBLISH, CALLER_SYSTEM, "{}")
        # Fresh authorization, no approval token and no completed-request replay.
        var result = self._bus.authorize(send)
        return (result.status == CAPABILITY_OK and not result.replayed
                and self._active and self._active.value() == current)
