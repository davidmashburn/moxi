"""Bounded radial and grid copies through existing similarity/group/journal machinery.

Keep the original; cell-major copies retain the source's selected paint
order. No new author representation or journal operation. The host must cancel
on direct transient edits/page changes as well as honor revision invalidation.
"""
from std.collections import List
from std.math import isfinite
from moxi_vector.studio import Studio, MAX_DRAWING_MARKS, MAX_DOCUMENT_KNOTS
from moxi_vector.visibility import InkBounds
from moxi_vector.affine import Affine, WidthPolicy
from transform import TransformLimits, selection_bounds, stage_transform
import base
import replica

comptime MIN_TOTAL = 3
comptime MAX_TOTAL = 16


comptime GRID_LIMIT = 8
comptime MIN_GAP = -50
comptime MAX_GAP = 150


@fieldwise_init
struct Grid(ImplicitlyCopyable):
    """Row-major pitch based on painted bounds. Cell zero is the original."""
    var columns: Int
    var rows: Int
    var gap_x: Int
    var gap_y: Int

    def total(self) -> Int:
        if (not 1 <= self.columns <= GRID_LIMIT or not 1 <= self.rows <= GRID_LIMIT
                or not MIN_GAP <= self.gap_x <= MAX_GAP or not MIN_GAP <= self.gap_y <= MAX_GAP):
            return 0
        return self.columns*self.rows

    def matrix(self, index: Int, box: InkBounds) raises -> Affine:
        if not 1 <= index < self.total():
            raise Error("Invalid grid cell")
        var width = box.x1-box.x0
        var height = box.y1-box.y0
        # Permit a one-dimensional motif without stacking every copy on it.
        var dx = (width if width > 0 else 1.0)*Float64(100+self.gap_x)/100
        var dy = (height if height > 0 else 1.0)*Float64(100+self.gap_y)/100
        return Affine(0, 1, 0, 0, WidthPolicy.KEEP,
                          dx*Float64(index%self.columns), dy*Float64(index//self.columns))


def radial_matrix(index: Int, total: Int, pivot_x: Float64, pivot_y: Float64) raises -> Affine:
    if not MIN_TOTAL <= total <= MAX_TOTAL or not 1 <= index < total:
        raise Error("Invalid radial count or index")
    return Affine(360*Float64(index)/Float64(total), 1, pivot_x, pivot_y, WidthPolicy.KEEP)


@fieldwise_init
struct RepeatPhase(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime BUILDING = Self(0)
    comptime DONE = Self(1)
    comptime FAILED = Self(2)
    comptime CANCELLED = Self(3)
    comptime TAKEN = Self(4)


struct RepeatDraft(Movable):
    var slots: List[Int]
    var total: Int
    var grid: Optional[Grid]
    var box: InkBounds
    var pivot_x: Float64
    var pivot_y: Float64
    var revision: UInt64
    var layer: Int
    var limits: TransformLimits
    var next_copy: Int
    var new_marks: Int
    var encoded_upper_bytes: Int
    var phase: RepeatPhase
    var _stage: Studio
    var _author: Int

    def __init__(out self, source: Studio, slots: List[Int], total: Int,
                 page_width: Float64, page_height: Float64,
                 limits: TransformLimits = TransformLimits(),
                 grid: Optional[Grid] = None) raises:
        if grid:
            if total < 2 or total != grid.value().total():
                raise Error("Invalid grid size or gap")
        elif not MIN_TOTAL <= total <= MAX_TOTAL:
            raise Error("Invalid radial count")
        if (not isfinite(page_width) or not isfinite(page_height)
                or page_width < 1 or page_width > Float64(base.MAX_PAGE)
                or page_height < 1 or page_height > Float64(base.MAX_PAGE)):
            raise Error("Invalid page")
        # Existing validation enforces editable current layer and ordered slots.
        self.box = selection_bounds(source, slots, limits)
        self.grid = grid
        var copies = total-1
        var marks = len(slots)*copies
        if marks > limits.max_marks or len(source.marks)+marks > MAX_DRAWING_MARKS:
            raise Error("Repeat mark budget")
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
                samples += source.curve_info[row].sample_count()
                # A similarity preserves compact handle-equality tags, or collapses
                # distinctions through rounding. This is a frame size upper bound.
                payload += 4+base.pen_payload_bytes(source.curves[row],source.curve_info[row].outline,
                                                   Bool(source.gradients.get(row).end),source.gradients.get(row).radial,
                                                   source.gradients.get(row).stops.count(),Bool(source.gradients.get(row).stops.fades))
            else:
                author += len(mark.points)
                payload += 20+24*len(mark.points)
        if ((author+samples)*copies > limits.max_geometry
                or source.curve_knots_used+knots*copies > MAX_DOCUMENT_KNOTS):
            raise Error("Repeat author/derived geometry budget")
        var upper = replica.HEADER+payload*copies
        if upper > limits.max_bytes:
            raise Error("Repeat journal budget")
        self.slots = slots.copy()
        self.total = total
        self.pivot_x = page_width/2
        self.pivot_y = page_height/2
        self.revision = source.revision
        self.layer = source.current_layer
        self.limits = limits
        self.next_copy = 1
        self.new_marks = marks
        self.encoded_upper_bytes = upper
        self.phase = RepeatPhase.BUILDING
        self._stage = Studio()
        self._author = 0

    def matrix(self, copy: Int) raises -> Affine:
        """Also usable by existing read-only transform preview geometry."""
        if self.grid:
            return self.grid.value().matrix(copy, self.box)
        return radial_matrix(copy, self.total, self.pivot_x, self.pivot_y)

    def current(self, source: Studio) -> Bool:
        return (self.revision == source.revision and self.layer == source.current_layer
                and not source.active and source.editable(self.layer))

    def cancel(mut self):
        self._stage = Studio()
        self.phase = RepeatPhase.CANCELLED

    def _check(mut self, source: Studio) raises:
        if not self.current(source):
            self._stage = Studio()
            self.phase = RepeatPhase.FAILED
            raise Error("Repeat source changed")

    def advance(mut self, source: Studio, max_copies: Int = 1) raises -> Bool:
        """One burst per cell by default; does not publish or mutate source.

        This is not a vertex-budgeted input-frame operation. Each whole cell
        may visit the selected geometry and flatten cubics, bounded by limits.
        """
        if not 1 <= max_copies <= 15:
            raise Error("Invalid repeat work budget")
        self._check(source)
        if self.phase == RepeatPhase.DONE:
            return True
        if self.phase != RepeatPhase.BUILDING:
            raise Error("Repeat draft is not building")
        try:
            var stop = min(self.total, self.next_copy+max_copies)
            while self.next_copy < stop:
                var part = stage_transform(source, self.slots,
                                           self.matrix(self.next_copy), self.limits)
                var author = 0
                for index in range(len(part.marks)):
                    ref mark = part.marks[index]
                    author += part.curves[Int(mark.curve)].count() if mark.curve >= 0 else len(mark.points)
                if self._author+author+self._stage.curve_samples_used+part.curve_samples_used > self.limits.max_geometry:
                    raise Error("Repeat flattening budget")
                self._stage.append_group(part^, 0)
                self._author += author
                self.next_copy += 1
            if self.next_copy == self.total:
                self.phase = RepeatPhase.DONE
            return self.phase == RepeatPhase.DONE
        except:
            self._stage = Studio()
            self.phase = RepeatPhase.FAILED
            raise

    def take(mut self, source: Studio) raises -> Studio:
        self._check(source)
        if self.phase != RepeatPhase.DONE:
            raise Error("Repeat draft is incomplete")
        var result = Studio()
        swap(result, self._stage)
        self.phase = RepeatPhase.TAKEN
        return result^


def stage_radial(source: Studio, slots: List[Int], total: Int,
                 page_width: Float64, page_height: Float64,
                 limits: TransformLimits = TransformLimits()) raises -> Studio:
    var draft = RepeatDraft(source, slots, total, page_width, page_height, limits)
    while not draft.advance(source):
        pass
    return draft.take(source)
