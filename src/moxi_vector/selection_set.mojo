"""Merge ordered selection slots incrementally, preserving the live selection."""
from std.utils import StaticTuple
from .lasso import LassoSelection, LASSO_MAX_RESULTS
from .studio import Studio
from .visibility import InkBounds, paint_position


comptime MAX_INDICATORS = 64
comptime INDICATOR_POINTS = 4096


struct SelectionBoxes(Movable):
    var _bounds: StaticTuple[SIMD[DType.float64, 4], MAX_INDICATORS]

    def __init__(out self):
        self._bounds = StaticTuple[SIMD[DType.float64, 4], MAX_INDICATORS](0)

    def __getitem__(self, i: Int) -> InkBounds:
        var b = self._bounds[i]
        return InkBounds(b[0], b[1], b[2], b[3])


def _cached_box(studio: Studio, slot: Int) -> InkBounds:
    ref layer = studio.layers[studio.current_layer]
    var i = paint_position(layer.slots, slot)
    if 0 <= i < layer.visibility.count():
        return layer.visibility.cached_bounds(i)
    return InkBounds.empty()


def collect_boxes(studio: Studio, slots: List[Int], mut boxes: SelectionBoxes) -> Bool:
    """Use only a complete set of valid boxes. Never label just a prefix."""
    if not 2 <= len(slots) <= MAX_INDICATORS:
        return False
    var remaining = INDICATOR_POINTS
    for i in range(len(slots)):
        var slot = slots[i]
        if not studio.can_touch(slot):
            return False
        var box = _cached_box(studio, slot)
        if not box.valid():
            remaining -= len(studio.marks[slot].points)
            if remaining < 0:
                return False
            box = studio.bounds(slot)
            if not box.valid():
                return False
        boxes._bounds[i] = SIMD[DType.float64, 4](box.x0, box.y0, box.x1, box.y1)
    return True


@fieldwise_init
struct Combine(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime REPLACE = Self(0)
    comptime ADD = Self(1)
    comptime SUBTRACT = Self(2)


struct SetMerge(Movable):
    var _picked: LassoSelection
    var _next: LassoSelection
    var _mode: Combine
    var _layer: Int
    var _revision: UInt64
    var _prior: Int
    var _hits: Int
    var _finished: Bool

    def __init__(out self, studio: Studio, prior: LassoSelection, var picked: LassoSelection,
                 mode: Combine) raises:
        if mode != Combine.ADD and mode != Combine.SUBTRACT:
            raise Error("Unknown selection operation")
        self._next = LassoSelection()
        var needed = len(prior.slots)
        if mode == Combine.ADD:
            needed += len(picked.slots)
            self._next.bounds = prior.bounds.union(picked.bounds)
        self._next.slots.reserve(min(LASSO_MAX_RESULTS,needed))
        self._picked = picked^
        self._mode = mode
        self._layer = studio.current_layer
        self._revision = studio.revision
        self._prior = 0
        self._hits = 0
        self._finished = False

    def advance(mut self, studio: Studio, prior: LassoSelection, budget: Int = 8192) raises -> Bool:
        """Caller keeps prior unchanged. Like lasso, may finish one uncached long mark."""
        if self._revision != studio.revision or self._layer != studio.current_layer or self._finished:
            raise Error("Stale selection merge")
        ref left = prior.slots
        ref right = self._picked.slots
        var work = 0
        while self._prior < len(left) or self._hits < len(right):
            if work >= budget:
                return False
            work += 1
            var a = left[self._prior] if self._prior < len(left) else LASSO_MAX_RESULTS
            var b = right[self._hits] if self._hits < len(right) else LASSO_MAX_RESULTS
            if not 0 <= min(a,b) < LASSO_MAX_RESULTS:
                raise Error("Invalid selection slot")
            if a <= b:
                self._prior += 1
            if b <= a:
                self._hits += 1
            if self._mode == Combine.SUBTRACT and b <= a:
                continue
            var slot = min(a,b)
            var n = len(self._next.slots)
            if (not studio.can_touch(slot) or n >= LASSO_MAX_RESULTS
                    or (n > 0 and slot <= self._next.slots[n-1])):
                raise Error("Selection changed while merging")
            self._next.slots.append(slot)
            if self._mode == Combine.SUBTRACT:
                var box = _cached_box(studio, slot)
                if box.valid():
                    self._next.bounds = self._next.bounds.union(box)
                else:
                    work += len(studio.marks[slot].points)
                    self._next.bounds = self._next.bounds.union(studio.bounds(slot))
        self._finished = True
        return True

    def take_result(mut self) raises -> LassoSelection:
        if not self._finished:
            raise Error("Selection merge incomplete")
        self._finished = False
        var result = LassoSelection()
        swap(result,self._next)
        return result^
