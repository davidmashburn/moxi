"""Saved page-space selections. Each populated slot is a frozen coverage map.

Layer masks use the same tile representation, but they move with a layer.
A saved selection always starts at the page origin and never composites.
"""
from moxi.pixel_channel import ChannelRef, SIDE
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_mask import LayerMask


comptime SELECTION_SLOTS = 8


@fieldwise_init
struct _Change(ImplicitlyCopyable):
    var slot: Int
    var other: ChannelRef


def _cost(channel: ChannelRef) -> Int:
    return channel.storage_units()*(SIDE*SIDE//8)


struct SavedSelections(Movable):
    """Keep active, undo and redo payloads charged until a branch is pruned."""
    var _slots: List[ChannelRef]
    var _history: List[_Change]
    var _cursor: Int
    var _bytes: Int
    var count: Int

    def __init__(out self):
        self._slots = List[ChannelRef]()
        self._history = List[_Change]()
        self._cursor = 0
        self._bytes = 0
        self.count = 0

    def occupied(self, slot: Int) -> Bool:
        return 0 <= slot < len(self._slots) and self._slots[slot].active()

    def get(self, slot: Int) raises -> ChannelRef:
        if not 0 <= slot < SELECTION_SLOTS:
            raise Error("Invalid selection slot")
        return self._slots[slot] if len(self._slots) else ChannelRef()

    def recall(self, slot: Int) raises -> PixelMarquee:
        return LayerMask(self.get(slot)).selection(0,0)

    def retained_bytes(self) -> Int:
        return self._bytes

    def check(self, slot: Int, channel: ChannelRef, available: Int) raises:
        if self.get(slot) == channel:
            raise Error("Saved selection unchanged")
        if _cost(channel) > available:
            raise Error("Not enough memory to retain this selection")

    def install(mut self, slot: Int, channel: ChannelRef, available: Int) raises:
        """Populate a history-free drawing while decoding its base snapshot."""
        if len(self._history) or not channel.active() or self.get(slot).active():
            raise Error("Invalid saved selection snapshot")
        self.check(slot,channel,available)
        self._allocate()
        self._slots[slot] = channel
        self._bytes += _cost(channel)
        self.count += 1

    def _allocate(mut self):
        if not len(self._slots):
            self._slots = List[ChannelRef](length=SELECTION_SLOTS,fill=ChannelRef())

    def discard_redo(mut self):
        while len(self._history) > self._cursor:
            self._bytes -= _cost(self._history.pop().other)

    def _record(mut self, slot: Int, channel: ChannelRef):
        # Studio has checked the change and removed any redo branch.
        assert len(self._history) == self._cursor
        self._allocate()
        self._history.append(_Change(slot,channel))
        self._bytes += _cost(channel)
        self._restore(False)

    def _restore(mut self, undoing: Bool):
        self._cursor -= Int(undoing)
        ref edit = self._history[self._cursor]
        ref current = self._slots[edit.slot]
        self.count += Int(edit.other.active())-Int(current.active())
        swap(current,edit.other)
        self._cursor += Int(not undoing)
