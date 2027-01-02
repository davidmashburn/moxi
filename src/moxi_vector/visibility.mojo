"""Portable paint-order bounds with optional 32-mark blocks and 4096-mark pages.

One cache per Layer.slots display list; positions are not global mark ids.
Read hidden/layer style from the model at draw time. Update on every geometry
change, including preview/cancel and undo/redo; length alone is not a revision.
A byte-capped cached prefix is followed by an always-visible uncached tail.
No points, ids, visibility flags or query-result arrays are copied here.
"""
from std.collections import List
from std.math import isfinite
from std.sys import size_of
from .layer_slots import LayerSlots
from .ink import InkVertex

comptime VISIBILITY_BLOCK = 32
comptime _PAGE_SHIFT = 12
comptime BOUNDS_PAGE = 1 << _PAGE_SHIFT
comptime VISIBILITY_MAX_BYTES = 64*1024*1024


@fieldwise_init
struct InkBounds(ImplicitlyCopyable, Equatable):
    var x0: Float64
    var y0: Float64
    var x1: Float64
    var y1: Float64

    @staticmethod
    def empty() -> Self:
        return Self(1,1,-1,-1)

    @staticmethod
    def uncullable() -> Self:
        var infinity = Float64(1)/Float64(0)
        return Self(-infinity,-infinity,infinity,infinity)

    def valid(self) -> Bool:
        return (isfinite(self.x0) and isfinite(self.y0) and isfinite(self.x1)
                and isfinite(self.y1) and self.x0 <= self.x1 and self.y0 <= self.y1)

    def is_empty(self) -> Bool:
        return self.x0 > self.x1 or self.y0 > self.y1

    def safe(self) -> Self:
        if self.valid() or self == Self.empty():
            return self
        return Self.uncullable()

    def overlaps(self, other: Self) -> Bool:
        return (not self.is_empty() and not other.is_empty() and self.x0 <= other.x1
                and self.y0 <= other.y1 and self.x1 >= other.x0 and self.y1 >= other.y0)

    def contains(self, other: Self) -> Bool:
        return (not other.is_empty() and self.x0 <= other.x0 and self.y0 <= other.y0
                and self.x1 >= other.x1 and self.y1 >= other.y1)

    def union(self, other: Self) -> Self:
        if self.is_empty():
            return other
        if other.is_empty():
            return self
        return Self(min(self.x0,other.x0),min(self.y0,other.y0),
                    max(self.x1,other.x1),max(self.y1,other.y1))


def ink_vertex_bounds(p: InkVertex) -> InkBounds:
    if (not isfinite(p.x) or not isfinite(p.y) or not isfinite(p.width)
            or abs(p.x)>1e12 or abs(p.y)>1e12 or p.width<0 or p.width>1e6):
        return InkBounds.uncullable()
    var radius = p.width/2
    # Outward numerical guard covers normal/quad arithmetic at large coords.
    var guard = 8e-15*max(1.0,max(radius,max(abs(p.x),abs(p.y))))
    return InkBounds(p.x-radius-guard,p.y-radius-guard,
                     p.x+radius+guard,p.y+radius+guard)


def ink_bounds(points: List[InkVertex]) -> InkBounds:
    """O(points), constant scratch. Disc AABBs also contain every quad vertex.

    Invalid input fails open. Empty input has canonical empty bounds. No model
    mutation, simplification or author-point copy occurs.
    """
    var result = InkBounds.empty()
    for p in points:
        var box = ink_vertex_bounds(p)
        if not box.valid():
            return box
        result = result.union(box)
    return result


def paint_position(slots: LayerSlots, global_slot: Int) -> Int:
    return slots.position(global_slot)


def paint_position(slots: List[Int], global_slot: Int) -> Int:
    """Binary search an ascending flat slot list, or -1."""
    var lo = 0
    var hi = len(slots)
    while lo < hi:
        var mid = lo+(hi-lo)//2
        if slots[mid] < global_slot:
            lo = mid+1
        else:
            hi = mid
    if lo<len(slots) and slots[lo] == global_slot:
        return lo
    return -1


struct _BoundPages(Movable, Sized):
    """Exact rows. Only the final page may have fewer than BOUNDS_PAGE slots."""
    var pages: List[List[InkBounds]]
    var count: Int
    var capacity: Int
    # A whole block inside the view is a contiguous run of hits unless
    # it could contain an empty row. Stale True only disables that shortcut.
    var may_have_empty: Bool

    def __init__(out self):
        self.pages = List[List[InkBounds]]()
        self.count = 0
        self.capacity = 0
        self.may_have_empty = False

    def __len__(self) -> Int:
        return self.count

    @always_inline
    def __getitem__(self, i: Int) -> InkBounds:
        return self.pages[i >> _PAGE_SHIFT][i & (BOUNDS_PAGE-1)]

    def __setitem__(mut self, i: Int, box: InkBounds):
        self.may_have_empty |= box.is_empty()
        self.pages[i >> _PAGE_SHIFT][i & (BOUNDS_PAGE-1)] = box

    def retained_bytes(self) -> Int:
        return self.capacity*size_of[InkBounds]() + self.pages.capacity()*size_of[List[InkBounds]]()

    def grow(mut self, limit: Int) -> Bool:
        var page = self.count >> _PAGE_SHIFT
        var directory = self.pages.capacity()
        if page == directory:
            directory = max(1,2*directory)
        var available = (limit-directory*size_of[List[InkBounds]]())//size_of[InkBounds]()
        if available <= self.count:
            return False
        var target = min(BOUNDS_PAGE,available-page*BOUNDS_PAGE)
        if page == 0:
            target = min(target,max(32,2*self.capacity))
        if page == len(self.pages):
            self.pages.reserve(directory)
            self.pages.append(List[InkBounds](capacity=target))
        else:
            self.pages[page].reserve(target)
        self.capacity = page*BOUNDS_PAGE+self.pages[page].capacity()
        return True

    @always_inline
    def append(mut self, box: InkBounds):
        ref page = self.pages[self.count >> _PAGE_SHIFT]
        var row = self.count & (BOUNDS_PAGE-1)
        # Clear and truncate only change the logical length. Never read a
        # retained row again until an append overwrites it.
        if row < len(page):
            page[row] = box
        else:
            page.append(box)
        self.may_have_empty |= box.is_empty()
        self.count += 1


struct PaintVisibility(Movable):
    var _boxes: _BoundPages
    var _blocks: List[InkBounds]
    # Only complete pages. Partial pages always use individual blocks.
    var _summaries: List[InkBounds]
    var _all: InkBounds
    var _generation: UInt64
    var max_bytes: Int
    var use_blocks: Bool

    def __init__(out self, max_bytes: Int = 8*1024*1024, use_blocks: Bool = True):
        self._boxes = _BoundPages()
        self._blocks = List[InkBounds]()
        self._summaries = List[InkBounds]()
        self._all = InkBounds.empty()
        self._generation = 0
        self.max_bytes = max(0,min(VISIBILITY_MAX_BYTES,max_bytes))
        self.use_blocks = use_blocks

    # Single-step access for input queries that cannot block until the next
    # visible object. Positions at or beyond count() need the uncached path.
    def generation(self) -> UInt64:
        return self._generation

    def storage_identity(self) -> Int:
        return Int(self._boxes.pages.unsafe_ptr())

    def prefix_overlaps(self, view: InkBounds) -> Bool:
        return self._all.overlaps(view)

    def block_overlaps(self, block: Int, view: InkBounds) -> Bool:
        return self._blocks[block].overlaps(view)

    @always_inline
    def page_overlaps(self, page: Int, view: InkBounds) -> Bool:
        return page >= len(self._summaries) or self._summaries[page].overlaps(view)

    def cached_bounds(self, position: Int) -> InkBounds:
        return self._boxes[position]

    def count(self) -> Int:
        return len(self._boxes)

    def retained_bytes(self) -> Int:
        return self._boxes.retained_bytes()+(self._blocks.capacity()+self._summaries.capacity())*size_of[InkBounds]()

    def clear(mut self):
        """Discard cached rows, retain allocated capacity for reuse."""
        self._boxes.count = 0
        self._boxes.may_have_empty = False
        self._blocks.clear()
        self._summaries.clear()
        self._all = InkBounds.empty()
        self._generation += 1

    def release(mut self):
        """Discard all cached rows and release the directory, pages and blocks."""
        self._boxes = _BoundPages()
        self._blocks = List[InkBounds]()
        self._summaries = List[InkBounds]()
        self._all = InkBounds.empty()
        self._generation += 1

    @always_inline
    def previous_candidate(self, before: Int, view: InkBounds) -> Int:
        """Topmost candidate before a layer position. Callers exact-test it.

        Unindexed rows always participate. Hiding a mark does not invalidate
        paint positions, so a sweep can reuse this traversal without a list.
        """
        if before > len(self._boxes) or not view.valid():
            return before-1
        if not self._all.overlaps(view):
            return -1
        var i = before
        while i > 0:
            i -= 1
            if self.use_blocks and (i%32 == 31 or i+1 == len(self._boxes)):
                if i%BOUNDS_PAGE == BOUNDS_PAGE-1 and not self.page_overlaps(i >> _PAGE_SHIFT,view):
                    i -= BOUNDS_PAGE-1
                    continue
                if not self._blocks[i//32].overlaps(view):
                    i -= i%32
                    continue
            if self._boxes[i].overlaps(view):
                return i
        return -1

    def _room(mut self, requested_limit: Int) -> Bool:
        var limit = max(0,min(VISIBILITY_MAX_BYTES,self.max_bytes))
        if requested_limit>=0:
            limit = min(limit,requested_limit)
        if self.retained_bytes()>limit:
            return False
        var rows = len(self._boxes)+1
        var blocks = (rows+31)//32 if self.use_blocks else 0
        var block_cap = self._blocks.capacity()
        var pages = rows >> _PAGE_SHIFT if self.use_blocks else 0
        var page_cap = self._summaries.capacity()
        if rows <= self._boxes.capacity and blocks <= block_cap and pages <= page_cap:
            return True
        if pages > page_cap:
            page_cap = max(1,2*page_cap)
        if blocks > block_cap:
            block_cap = max(1,2*block_cap)
        var remaining = limit-(block_cap+page_cap)*size_of[InkBounds]()
        if rows > self._boxes.capacity:
            if not self._boxes.grow(remaining):
                return False
        elif self._boxes.retained_bytes() > remaining:
            return False
        self._blocks.reserve(block_cap)
        self._summaries.reserve(page_cap)
        if self.retained_bytes()>limit:
            # Defensive against a future stdlib capacity-rounding change.
            self.release()
            return False
        return True

    def append(mut self, bounds: InkBounds, max_bytes: Int = -1) -> Bool:
        """Append the next paint ordinal; on False draw all uncached tail rows.

        Append only while count matches the next layer ordinal. After a byte-cap
        failure the caller must not append later rows out of order.
        """
        if not self._room(max_bytes):
            return False
        var box = bounds.safe()
        var position = len(self._boxes)
        self._boxes.append(box)
        if self.use_blocks:
            if position%32 == 0:
                self._blocks.append(box)
            else:
                self._blocks[position//32] = self._blocks[position//32].union(box)
            if position%BOUNDS_PAGE == BOUNDS_PAGE-1:
                var summary = InkBounds.empty()
                for block in range(len(self._blocks)-BOUNDS_PAGE//VISIBILITY_BLOCK,len(self._blocks)):
                    summary = summary.union(self._blocks[block])
                self._summaries.append(summary)
        self._all = self._all.union(box)
        self._generation += 1
        return True

    def append_at(mut self, position: Int, bounds: InkBounds, max_bytes: Int = -1) -> Bool:
        """Safer append when the model may have an uncached tail or was cleared."""
        if position != len(self._boxes):
            return False
        return self.append(bounds,max_bytes)

    def _rebuild_block(mut self, block: Int):
        if not self.use_blocks:
            return
        var box = InkBounds.empty()
        for i in range(block*VISIBILITY_BLOCK,min(len(self._boxes),(block+1)*VISIBILITY_BLOCK)):
            box = box.union(self._boxes[i])
        self._blocks[block] = box
        # Like the layer union, a page can grow conservatively after an
        # edit. Never rescan an entire page during a one-object drag.
        var page = block//(BOUNDS_PAGE//VISIBILITY_BLOCK)
        if page < len(self._summaries):
            self._summaries[page] = self._summaries[page].union(box)

    def exchange_box(mut self, position: Int, mut carry: InkBounds):
        """Part of one rotation. Uncached sources must always survive culling."""
        if position < len(self._boxes):
            var previous = self._boxes[position]
            self._boxes[position] = carry
            carry = previous
        else:
            carry = InkBounds.uncullable()

    def move_box(mut self, source: Int, target: Int):
        """Copy into a gap. The next move overwrites the source or removes it."""
        if target < len(self._boxes):
            if source < len(self._boxes):
                self._boxes[target] = self._boxes[source]
            else:
                self._boxes[target] = InkBounds.uncullable()
                self._all = InkBounds.uncullable()

    def insert_box(mut self, target: Int, bounds: InkBounds):
        """Grow coarse bounds now. Finish with finish_block or finish_rotation."""
        if target < len(self._boxes):
            self._boxes[target] = bounds.safe()
            self._all = self._all.union(self._boxes[target])

    def finish_block(mut self, block: Int):
        """Publish consecutive insert_box changes to one cached block."""
        self._rebuild_block(block)
        self._generation += 1

    def finish_rotation(mut self, first: Int, total: Int):
        # A complete cached layer has the same union after a permutation.
        # An uncached box rotated into the prefix must never be culled.
        if first < len(self._boxes):
            if total > len(self._boxes):
                self._all = InkBounds.uncullable()
            if self.use_blocks:
                for block in range(first//VISIBILITY_BLOCK,len(self._blocks)):
                    self._rebuild_block(block)
        self._generation += 1

    def finish_exchange(mut self, cycles: List[Int32]):
        # Dense permutations benefit from one linear walk. A few distant
        # swaps should cost at most one block rebuild per moved mark.
        var low = len(self._boxes)
        var high = -1
        for item in cycles:
            var pos = -1-Int(item) if item < 0 else Int(item)
            if pos < len(self._boxes):
                low = min(low,pos)
                high = max(high,pos)
                self._all = self._all.union(self._boxes[pos])
        if self.use_blocks and high >= low:
            var first = low//VISIBILITY_BLOCK
            var stop = high//VISIBILITY_BLOCK+1
            if len(cycles) < stop-first:
                var previous = -1
                for item in cycles:
                    var pos = -1-Int(item) if item < 0 else Int(item)
                    var block = pos//VISIBILITY_BLOCK
                    if pos < len(self._boxes) and block != previous:
                        self._rebuild_block(block)
                        previous = block
            else:
                for block in range(first,stop):
                    self._rebuild_block(block)
        self._generation += 1

    def update(mut self, position: Int, bounds: InkBounds) -> Bool:
        """Replace one row; at most 32 bounds merge after source-bound computation."""
        if position<0 or position>=len(self._boxes):
            return False
        self.insert_box(position,bounds)
        self.finish_block(position//VISIBILITY_BLOCK)
        return True

    def invalidate(mut self, position: Int) -> Bool:
        """Mark a changing stroke uncullable until exact bounds are available."""
        return self.update(position,InkBounds.uncullable())

    def truncate(mut self, count: Int):
        """Append undo: discard cached ordinals beyond the new layer length."""
        var keep = max(0,count)
        if keep>=len(self._boxes):
            self._generation += 1
            return
        if keep == 0:
            self.clear()
            return
        self._boxes.count = keep
        while len(self._summaries) > (keep >> _PAGE_SHIFT):
            _ = self._summaries.pop()
        while len(self._blocks)>(keep+31)//32:
            _ = self._blocks.pop()
        if self.use_blocks:
            self._rebuild_block((keep-1)//32)
        self._generation += 1


struct VisibilityCursor(ImplicitlyCopyable):
    var position: Int
    var total_count: Int
    var cached_count: Int
    var view: InkBounds
    var generation: UInt64
    var storage_identity: Int
    var all_visible: Bool
    var use_blocks: Bool
    var inside_until: Int
    var bounds_tested: Int
    var blocks_tested: Int
    var fallback_rows: Int

    def __init__(out self, index: PaintVisibility, view: InkBounds, total_count: Int,
                 start: Int = 0, padding: Float64 = 0):
        self.total_count = max(0,total_count)
        self.position = max(0,min(start,self.total_count))
        self.cached_count = min(index.count(),self.total_count)
        self.generation = index._generation
        self.storage_identity = index.storage_identity()
        self.use_blocks = index.use_blocks
        self.inside_until = 0
        self.bounds_tested = 0
        self.blocks_tested = 0
        self.fallback_rows = 0
        self.view = view
        self.all_visible = not view.valid() or not isfinite(padding) or padding<0
        if not self.all_visible:
            self.view = InkBounds(view.x0-padding,view.y0-padding,view.x1+padding,view.y1+padding)
            self.all_visible = not self.view.valid() or self.view.contains(index._all)

    @always_inline
    def next(mut self, index: PaintVisibility) raises -> Int:
        """Next candidate paint position or -1. No mutation during a query."""
        if self.generation != index._generation or self.storage_identity != index.storage_identity():
            raise Error("Visibility changed during query; restart the frame")
        while self.position<self.total_count:
            var i = self.position
            if i>=self.cached_count:
                self.position += 1
                self.fallback_rows += 1
                return i
            if self.all_visible or i < self.inside_until:
                self.position += 1
                return i
            # Never scan beyond a temporarily shortened lasso slice.
            # Each aligned block is wholly contained in a single page.
            var end = min(self.cached_count,(i | (VISIBILITY_BLOCK-1))+1)
            if self.use_blocks and (i & (VISIBILITY_BLOCK-1)) == 0:
                if i%BOUNDS_PAGE == 0 and not index.page_overlaps(i >> _PAGE_SHIFT,self.view):
                    self.position = min(self.cached_count,i+BOUNDS_PAGE)
                    continue
                self.blocks_tested += 1
                var block = index._blocks[i//VISIBILITY_BLOCK]
                if not block.overlaps(self.view):
                    self.position = end
                    continue
                if not index._boxes.may_have_empty and self.view.contains(block):
                    self.inside_until = end
                    self.position += 1
                    return i
            ref page = index._boxes.pages[i >> _PAGE_SHIFT]
            var offset = i & (BOUNDS_PAGE-1)
            for j in range(i,end):
                self.position += 1
                self.bounds_tested += 1
                if page[offset].overlaps(self.view):
                    return j
                offset += 1
        return -1
