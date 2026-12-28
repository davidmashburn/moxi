"""Bounded radial copies through existing similarity/group/journal machinery.

Keep the original; rotation-major copies retain the source's selected paint
order. No new author representation or journal operation. The host must cancel
on direct transient edits/page changes as well as honor revision invalidation.
"""
from std.collections import List
from std.math import isfinite
from moxi_vector.studio import Studio, MAX_DRAWING_MARKS, MAX_DOCUMENT_KNOTS
from transform import Similarity, WidthPolicy, TransformLimits, selection_bounds, stage_transform
import base
import replica

comptime MIN_TOTAL = 3
comptime MAX_TOTAL = 16


def radial_matrix(index: Int, total: Int, pivot_x: Float64, pivot_y: Float64) raises -> Similarity:
    if not MIN_TOTAL <= total <= MAX_TOTAL or not 1 <= index < total:
        raise Error("Invalid radial count or index")
    return Similarity(360*Float64(index)/Float64(total), 1, pivot_x, pivot_y, WidthPolicy.KEEP)


@fieldwise_init
struct RadialPhase(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime BUILDING = Self(0)
    comptime DONE = Self(1)
    comptime FAILED = Self(2)
    comptime CANCELLED = Self(3)
    comptime TAKEN = Self(4)


struct RadialDraft(Movable):
    var slots: List[Int]
    var total: Int
    var pivot_x: Float64
    var pivot_y: Float64
    var revision: UInt64
    var layer: Int
    var limits: TransformLimits
    var next_rotation: Int
    var new_marks: Int
    var encoded_upper_bytes: Int
    var phase: RadialPhase
    var _stage: Studio
    var _author: Int

    def __init__(out self, source: Studio, slots: List[Int], total: Int,
                 page_width: Float64, page_height: Float64,
                 limits: TransformLimits = TransformLimits()) raises:
        if (not MIN_TOTAL <= total <= MAX_TOTAL or not isfinite(page_width) or not isfinite(page_height)
                or page_width < 1 or page_width > Float64(base.MAX_PAGE)
                or page_height < 1 or page_height > Float64(base.MAX_PAGE)):
            raise Error("Invalid radial count or page")
        # Existing validation enforces editable current layer and ordered slots.
        _ = selection_bounds(source, slots, limits)
        var copies = total-1
        var marks = len(slots)*copies
        if marks > limits.max_marks or len(source.marks)+marks > MAX_DRAWING_MARKS:
            raise Error("Radial mark budget")
        var author = 0
        var knots = 0
        var samples = 0
        var payload = 0
        for slot in slots:
            ref mark = source.marks[slot]
            if mark.curve >= 0:
                var row = Int(mark.curve)
                var count = source.curves[row].count()
                author += count
                knots += count
                samples += source.curve_info[row].samples
                # Rotation preserves compact handle-equality tags, or collapses
                # distinctions through rounding. This is a frame size upper bound.
                payload += 4+base.pen_payload_bytes(source.curves[row])
            else:
                author += len(mark.points)
                payload += 20+24*len(mark.points)
        if ((author+samples)*copies > limits.max_geometry
                or source.curve_knots_used+knots*copies > MAX_DOCUMENT_KNOTS):
            raise Error("Radial author/derived geometry budget")
        var upper = replica.HEADER+payload*copies
        if upper > limits.max_bytes:
            raise Error("Radial journal budget")
        self.slots = slots.copy()
        self.total = total
        self.pivot_x = page_width/2
        self.pivot_y = page_height/2
        self.revision = source.revision
        self.layer = source.current_layer
        self.limits = limits
        self.next_rotation = 1
        self.new_marks = marks
        self.encoded_upper_bytes = upper
        self.phase = RadialPhase.BUILDING
        self._stage = Studio()
        self._author = 0

    def matrix(self, copy: Int) raises -> Similarity:
        """Also usable by existing read-only transform preview geometry."""
        return radial_matrix(copy, self.total, self.pivot_x, self.pivot_y)

    def current(self, source: Studio) -> Bool:
        return (self.revision == source.revision and self.layer == source.current_layer
                and not source.active and source.editable(self.layer))

    def cancel(mut self):
        self._stage = Studio()
        self.phase = RadialPhase.CANCELLED

    def _check(mut self, source: Studio) raises:
        if not self.current(source):
            self._stage = Studio()
            self.phase = RadialPhase.FAILED
            raise Error("Radial source changed")

    def advance(mut self, source: Studio, max_rotations: Int = 1) raises -> Bool:
        """One burst per rotation by default; does not publish or mutate source.

        This is not a vertex-budgeted input-frame operation. Each whole rotation
        may visit the selected geometry and flatten cubics, bounded by limits.
        """
        if not 1 <= max_rotations <= 15:
            raise Error("Invalid radial work budget")
        self._check(source)
        if self.phase == RadialPhase.DONE:
            return True
        if self.phase != RadialPhase.BUILDING:
            raise Error("Radial draft is not building")
        try:
            var stop = min(self.total, self.next_rotation+max_rotations)
            while self.next_rotation < stop:
                var part = stage_transform(source, self.slots,
                                           self.matrix(self.next_rotation), self.limits)
                var author = 0
                for index in range(len(part.marks)):
                    ref mark = part.marks[index]
                    author += part.curves[Int(mark.curve)].count() if mark.curve >= 0 else len(mark.points)
                if self._author+author+self._stage.curve_samples_used+part.curve_samples_used > self.limits.max_geometry:
                    raise Error("Radial flattening budget")
                self._stage.append_group(part^, 0)
                self._author += author
                self.next_rotation += 1
            if self.next_rotation == self.total:
                self.phase = RadialPhase.DONE
            return self.phase == RadialPhase.DONE
        except:
            self._stage = Studio()
            self.phase = RadialPhase.FAILED
            raise

    def take(mut self, source: Studio) raises -> Studio:
        self._check(source)
        if self.phase != RadialPhase.DONE:
            raise Error("Radial draft is incomplete")
        var result = Studio()
        swap(result, self._stage)
        self.phase = RadialPhase.TAKEN
        return result^


def stage_radial(source: Studio, slots: List[Int], total: Int,
                 page_width: Float64, page_height: Float64,
                 limits: TransformLimits = TransformLimits()) raises -> Studio:
    var draft = RadialDraft(source, slots, total, page_width, page_height, limits)
    while not draft.advance(source):
        pass
    return draft.take(source)
