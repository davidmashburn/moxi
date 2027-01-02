"""Match paint attributes, select all or invert on the editable layer without geometry copies.

Single model-owning thread. Caller increments document_generation on reset/open
and cancels for any transient mutation outside revisioned Studio APIs.
No partial selection is published. Existing selection can remain visible.
"""
from std.sys import size_of
from std.math import isfinite
from moxi_vector.studio import Studio, LayerStyle
from moxi_vector.paint_match import Attribute, MatchSet, PaintReference, MAX_TOLERANCE, MAX_WEIGHT_STEPS, WEIGHT_STEP
from moxi_vector.visibility import InkBounds
from moxi_vector.fill import FILL_MAX_POINTS
from moxi_vector.lasso import LassoSelection, LASSO_MAX_RESULTS


@fieldwise_init
struct SamePaintState(Equatable, ImplicitlyCopyable):
    var value: UInt8
    comptime RUNNING = Self(0)
    comptime READY = Self(1)
    comptime CANCELLED = Self(2)
    comptime FAILED = Self(3)
    comptime TAKEN = Self(4)


# At most 32 KiB of existing indices move in a growth step on 64-bit
# hosts. After this, reserve once for the remaining possible matches.
comptime SPARSE_SLOTS = 4096


struct SamePaintScan(Movable):
    var state: SamePaintState
    var position: Int
    var total_count: Int
    var points_tested: Int
    var marks_tested: Int
    var _result: LassoSelection
    var _packed: List[Int]
    var whole_layer: Bool
    var _prior_owner: Int
    var _prior_count: Int
    var _excluded: Int
    var _properties: MatchSet
    var _tolerance: Int
    var _weight_tolerance: Float64
    var _reference: PaintReference
    var _generation: UInt64
    var _revision: UInt64
    var _layer: Int
    var _style: LayerStyle
    var _mark_count: Int
    var _mark_owner: Int
    var _slot_owner: Int
    var _cache_generation: UInt64
    var _max_results: Int
    var _slot: Int
    var _node: Int
    var _local: InkBounds

    def __init__(
        out self,
        studio: Studio,
        rgb: UInt32,
        document_generation: UInt64,
        max_results: Int = LASSO_MAX_RESULTS,
        whole_layer: Bool = False,
    ) raises:
        if (
            studio.active
            or not 0 <= studio.current_layer < len(studio.layers)
            or not 0 <= max_results <= LASSO_MAX_RESULTS
        ):
            raise Error("Invalid same-paint selection start")
        self.state = SamePaintState.RUNNING
        self.position = 0
        self.points_tested = 0
        self.marks_tested = 0
        self._result = LassoSelection()
        self._packed = List[Int]()
        self.whole_layer = whole_layer
        self._prior_owner = 0
        self._prior_count = 0
        self._excluded = 0
        self._properties = MatchSet.single(Attribute.RGB)
        self._tolerance = 0
        self._weight_tolerance = 0
        self._reference = PaintReference(rgb)
        self._generation = document_generation
        self._revision = studio.revision
        self._layer = studio.current_layer
        ref layer = studio.layers[self._layer]
        self._style = layer.style
        self._mark_count = len(studio.marks)
        self._mark_owner = studio.marks.storage_identity()
        self._slot_owner = layer.slots.storage_identity()
        self._cache_generation = layer.visibility.generation()
        self._max_results = max_results
        self._slot = -1
        self._node = 0
        self._local = InkBounds.empty()
        self.total_count = len(layer.slots) if studio.editable(
            self._layer
        ) else 0
        if self.total_count == 0:
            self.state = SamePaintState.READY

    @staticmethod
    def inverse(studio: Studio, prior: List[Int], document_generation: UInt64,
                max_results: Int = LASSO_MAX_RESULTS) raises -> Self:
        """Borrow the same ordered selection on each advance. Keep its contents
        unchanged until completion or cancellation, as for a lasso set merge.
        """
        var scan = Self(studio, 0, document_generation, max_results, whole_layer=True)
        if len(prior) > scan.total_count:
            raise Error("Stale selection for inversion")
        if len(prior):
            scan._prior_count = len(prior)
            scan._prior_owner = Int(prior.unsafe_ptr())
        return scan^

    def inverting(self) -> Bool:
        return self._prior_count > 0

    @staticmethod
    def from_slot(studio: Studio, slot: Int, attr: Attribute, document_generation: UInt64,
                  max_results: Int = LASSO_MAX_RESULTS, tolerance: Int = 0,
                  weight_steps: Int = 0) raises -> Self:
        return Self.from_properties(studio,slot,MatchSet.single(attr),document_generation,
                                    max_results,tolerance,weight_steps)

    @staticmethod
    def from_properties(studio: Studio, slot: Int, properties: MatchSet, document_generation: UInt64,
                        max_results: Int = LASSO_MAX_RESULTS, tolerance: Int = 0,
                        weight_steps: Int = 0) raises -> Self:
        if not 0 <= weight_steps <= MAX_WEIGHT_STEPS or (weight_steps != 0 and not properties.has(Attribute.WEIGHT)):
            raise Error("Invalid stroke weight tolerance")
        if not 0 <= tolerance <= MAX_TOLERANCE:
            raise Error("Invalid selection tolerance")
        if not studio.can_touch(slot):
            raise Error("Select a reference on this layer")
        var reference = PaintReference(studio,slot)
        if not reference.supports_all(properties):
            raise Error("Reference has no matching attribute")
        var scan = Self(studio,reference.primary,document_generation,max_results)
        scan._properties = properties
        scan._tolerance = tolerance
        scan._weight_tolerance = Float64(weight_steps)*WEIGHT_STEP
        scan._reference = reference
        return scan^

    def advance_frame(mut self, studio: Studio, document_generation: UInt64) raises -> Bool:
        # Matching dense ramps touches a separate stop table per candidate.
        # Keep the fast path for RGB and whole-layer selection.
        if self._properties.has(Attribute.FILL) or self._properties.has(Attribute.PAINT):
            return self.advance(studio,document_generation,16384,16384)
        return self.advance(studio,document_generation)

    def hits(self) -> Int:
        return len(self._result.slots)

    def retained_bytes(self) -> Int:
        var slots = self._result.slots.capacity() + self._packed.capacity()
        return slots * size_of[Int]()

    def cancel(mut self):
        self._result = LassoSelection()
        self._packed = List[Int]()
        self._slot = -1
        self.state = SamePaintState.CANCELLED

    def _validate(mut self, studio: Studio, generation: UInt64) raises:
        if (
            self.state != SamePaintState.RUNNING
            and self.state != SamePaintState.READY
        ):
            raise Error("Same-paint scan is not publishable")
        if (
            generation != self._generation
            or studio.active
            or studio.revision != self._revision
            or studio.current_layer != self._layer
            or len(studio.marks) != self._mark_count
            or studio.marks.storage_identity() != self._mark_owner
            or not 0 <= self._layer < len(studio.layers)
        ):
            self.state = SamePaintState.FAILED
            raise Error("Document changed; restart same-paint selection")
        ref layer = studio.layers[self._layer]
        if (
            layer.style != self._style
            or layer.slots.storage_identity() != self._slot_owner
            or (len(layer.slots) != self.total_count and self.total_count != 0)
            or layer.visibility.generation() != self._cache_generation
        ):
            self.state = SamePaintState.FAILED
            raise Error("Layer changed; restart same-paint selection")

    def _finish_mark(mut self, studio: Studio) raises:
        if len(self._result.slots) >= self._max_results:
            self.state = SamePaintState.FAILED
            raise Error("Same-paint selection exceeds result limit")
        var delta = studio.offset(self._slot)
        var b = self._local
        self._append(InkBounds(b.x0 + delta.x, b.y0 + delta.y, b.x1 + delta.x, b.y1 + delta.y))

    @always_inline
    def _append(mut self, box: InkBounds):
        self._result.bounds = self._result.bounds.union(box)
        var n = len(self._result.slots)
        if n == self._result.slots.capacity():
            # Position already includes the mark being finished.
            # Each unconsumed prior slot rules out one remaining candidate.
            var remaining = self.total_count - self.position - (self._prior_count - self._excluded)
            var bound = min(self._max_results, n + 1 + remaining)
            if n < SPARSE_SLOTS:
                bound = min(bound, max(1, 2 * n))
            self._result.slots.reserve(bound)
        self._result.slots.append(self._slot)
        self._slot = -1

    def _publish(mut self, budget: Int):
        # A cluster at the front can leave most of a large reservation
        # unused. Keep the ordered result intact until the tight copy is
        # complete. Every subsequent advance still validates the document.
        var n = len(self._result.slots)
        if self._result.slots.capacity() > 2 * n:
            if budget <= 0:
                return
            if not len(self._packed):
                self._packed.reserve(n)
            var start = len(self._packed)
            var stop = start + min(n - start, budget)
            for i in range(start, stop):
                self._packed.append(self._result.slots[i])
            if len(self._packed) < n:
                return
            swap(self._result.slots, self._packed)
            self._packed = List[Int]()
        self.state = SamePaintState.READY

    def advance(
        mut self,
        studio: Studio,
        document_generation: UInt64,
        max_marks: Int = 131072,
        max_points: Int = 131072,
        prior: List[Int] = List[Int](),
    ) raises -> Bool:
        """Hard work limits include a partially scanned giant source mark.

        Checks budgets per row / vertex, including hidden and nonmatching rows.
        Each index copied at publication uses one unit of the row budget.
        Valid cached bounds already include translation. On a miss use exact
        CurveInfo bounds or resume scanning author vertices inside a long mark.
        Cancel or bump generation on all transient writes bypassing Studio.revision.
        Cache epochs are an additional guard, not a replacement for that rule.
        """
        self._validate(studio, document_generation)
        if len(prior) != self._prior_count or (len(prior) and Int(prior.unsafe_ptr()) != self._prior_owner):
            self.state = SamePaintState.FAILED
            raise Error("Selection changed during inversion")
        if self.state == SamePaintState.READY:
            return True
        if max_marks <= 0 or max_points <= 0:
            return False
        if self.inverting():
            return self._scan[True](studio, max_marks, max_points, prior)
        return self._scan[False](studio, max_marks, max_points, prior)

    def _scan[exclude: Bool](mut self, studio: Studio, max_marks: Int, max_points: Int,
                             prior: List[Int]) raises -> Bool:
        var rows = 0
        var points = 0
        while rows < max_marks or self._slot >= 0:
            if self._slot < 0:
                if self.position >= self.total_count:
                    break
                ref layer = studio.layers[self._layer]
                var slot = layer.slots[self.position]
                self.position += 1
                rows += 1
                comptime if exclude:
                    if self._excluded < self._prior_count:
                        var next = prior[self._excluded]
                        if (next < slot or (next == slot and not studio.can_touch(slot))
                                or (next > slot and self._prior_count - self._excluded > self.total_count - self.position)):
                            self.state = SamePaintState.FAILED
                            raise Error("Invalid selection for inversion")
                        if next == slot:
                            self._excluded += 1
                            continue
                if (
                    not studio.can_touch(slot)
                    or (not self.whole_layer and not self._reference.matches_all(
                        studio, slot, self._properties, self._tolerance, self._weight_tolerance
                    ))
                ):
                    continue
                if len(self._result.slots) >= self._max_results:
                    self.state = SamePaintState.FAILED
                    raise Error("Same-paint selection exceeds result limit")
                self.marks_tested += 1
                self._slot = slot
                if self.position <= layer.visibility.count():
                    var box = layer.visibility.cached_bounds(self.position - 1)
                    if box.valid():
                        self._append(box)
                        continue
                self._node = 0
                self._local = InkBounds.empty()
                ref mark = studio.marks[slot]
                if mark.curve >= 0:
                    self._local = studio.local_bounds(mark)
                    self._finish_mark(studio)
                    continue
                if mark.filled and len(mark.points) > FILL_MAX_POINTS:
                    self._finish_mark(studio)
                    continue
            ref mark = studio.marks[self._slot]
            while self._node < len(mark.points) and points < max_points:
                var p = mark.points[self._node]
                self._node += 1
                points += 1
                self.points_tested += 1
                if (
                    not isfinite(p.x)
                    or not isfinite(p.y)
                    or abs(p.x) > 1e12
                    or abs(p.y) > 1e12
                    or (
                        not mark.filled
                        and (
                            not isfinite(p.width)
                            or p.width < 0
                            or p.width > 1e6
                        )
                    )
                ):
                    self._local = (
                        InkBounds.empty() if mark.filled else InkBounds.uncullable()
                    )
                    self._node = len(mark.points)
                    break
                if mark.filled:
                    self._local = self._local.union(
                        InkBounds(p.x, p.y, p.x, p.y)
                    )
                else:
                    var radius = p.width / 2
                    var guard = 8e-15 * max(
                        1.0, max(radius, max(abs(p.x), abs(p.y)))
                    )
                    self._local = self._local.union(
                        InkBounds(
                            p.x - radius - guard,
                            p.y - radius - guard,
                            p.x + radius + guard,
                            p.y + radius + guard,
                        )
                    )
            if self._node == len(mark.points):
                self._finish_mark(studio)
            if points >= max_points:
                break
        self._result.candidates = self.position
        self._result.marks_tested = self.marks_tested
        if self.position == self.total_count and self._slot < 0:
            if self._excluded != self._prior_count:
                self.state = SamePaintState.FAILED
                raise Error("Selection outside the current layer")
            self._publish(max_marks - rows)
        return self.state == SamePaintState.READY

    def take_result(
        mut self, studio: Studio, document_generation: UInt64
    ) raises -> LassoSelection:
        self._validate(studio, document_generation)
        if self.state != SamePaintState.READY:
            raise Error("Same-paint scan is incomplete")
        self.state = SamePaintState.TAKEN
        var result = self._result^
        self._result = LassoSelection()
        return result^
