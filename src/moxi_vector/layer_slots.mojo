"""Append-only paint order for one layer. Undo removes a suffix."""
from std.sys import size_of


struct _Block(Movable):
    var first: Int32
    var step: Int32
    var explicit_slots: List[Int32]

    def __init__(out self, first: Int):
        self.first = Int32(first)
        self.step = 1
        self.explicit_slots = List[Int32]()

    @always_inline
    def at(self, offset: Int) -> Int:
        if len(self.explicit_slots):
            return Int(self.explicit_slots[offset])
        return Int(self.first)+offset*Int(self.step)


struct LayerSlots(Movable, Sized):
    """Constant-time indexing. Regular blocks need no individual slot array."""
    comptime SHIFT = 10
    comptime BLOCK = 1 << Self.SHIFT
    var _blocks: List[_Block]
    var _count: Int

    def __init__(out self):
        self._blocks = List[_Block]()
        self._count = 0

    def __len__(self) -> Int:
        return self._count

    def reserve(mut self, count: Int):
        """Reserve the directory. Only irregular input needs extra storage."""
        if count > 0:
            self._blocks.reserve((count+Self.BLOCK-1) >> Self.SHIFT)

    def storage_identity(self) -> Int:
        return Int(self._blocks.unsafe_ptr()) if len(self._blocks) else 0

    def retained_bytes(self) -> Int:
        var size = self._blocks.capacity()*size_of[_Block]()
        for i in range(len(self._blocks)):
            size += self._blocks[i].explicit_slots.capacity()*size_of[Int32]()
        return size

    @always_inline
    def __getitem__(self, position: Int) -> Int:
        assert 0 <= position < self._count
        return self._blocks[position >> Self.SHIFT].at(position & (Self.BLOCK-1))

    @always_inline
    def append(mut self, slot: Int):
        # Studio appends increasing nonnegative global slots (at most 2^20 marks).
        assert 0 <= slot <= 2147483647
        var offset = self._count & (Self.BLOCK-1)
        if not offset:
            self._blocks.append(_Block(slot))
        else:
            ref block = self._blocks[self._count >> Self.SHIFT]
            if len(block.explicit_slots):
                block.explicit_slots.append(Int32(slot))
            elif offset == 1 and slot > Int(block.first):
                block.step = Int32(slot)-block.first
            elif Int(block.first)+offset*Int(block.step) != slot:
                # Materialize only this block. Stay explicit on partial undo
                # so repeated undo/redo at the first exception is cheap.
                self._expand(offset,slot)
        self._count += 1

    def _expand(mut self, offset: Int, slot: Int):
        ref block = self._blocks[self._count >> Self.SHIFT]
        var capacity = 4
        while capacity <= offset:
            capacity *= 2
        block.explicit_slots.reserve(capacity)
        for i in range(offset):
            block.explicit_slots.append(block.first+Int32(i)*block.step)
        block.explicit_slots.append(Int32(slot))

    def pop(mut self) -> Int:
        assert self._count > 0
        self._count -= 1
        var offset = self._count & (Self.BLOCK-1)
        if not offset:
            return Int(self._blocks.pop().first)
        ref block = self._blocks[self._count >> Self.SHIFT]
        if len(block.explicit_slots):
            return Int(block.explicit_slots.pop())
        return block.at(offset)

    def position(self, slot: Int) -> Int:
        """Find the block by its first slot, then resolve gaps within it."""
        if not self._count or slot < Int(self._blocks[0].first):
            return -1
        # A contiguous prefix on the first layer needs no directory search.
        if slot < self._count and self[slot] == slot:
            return slot
        var lo = 0
        var hi = len(self._blocks)
        while lo+1 < hi:
            var mid = (lo+hi)//2
            if Int(self._blocks[mid].first) <= slot:
                lo = mid
            else:
                hi = mid
        var start = lo << Self.SHIFT
        ref block = self._blocks[lo]
        var n = min(Self.BLOCK,self._count-start)
        if not len(block.explicit_slots):
            var d = slot-Int(block.first)
            var step = Int(block.step)
            if d > (n-1)*step or d%step:
                return -1
            return start+d//step
        lo = 0
        hi = n
        while lo < hi:
            var mid = (lo+hi)//2
            if Int(block.explicit_slots[mid]) < slot:
                lo = mid+1
            else:
                hi = mid
        if lo < n and Int(block.explicit_slots[lo]) == slot:
            return start+lo
        return -1
