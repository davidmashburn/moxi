"""An editable stroke list. Only the active stroke needs preview geometry."""
from std.collections import List
from .visibility import InkBounds, PaintVisibility, ink_bounds, paint_position
from .fill import fill_bounds, fill_valid
from .bezier import BezierPath, BezierKnot, BezierKind, flatten_bezier, bezier_fill_valid, bezier_bounds
from .ink import InkBrush, InkSample, InkVertex, LiveInk, BrushTip, ink_quad


struct Mark(Movable):
    # Freehand and polygon vertices. A Pen path has no resident polyline.
    var points: List[InkVertex]
    var color: UInt32
    var hidden: Bool
    var filled: Bool
    var placement: Int32
    var curve: Int32
    var layer: Int

    def __init__(out self, var points: List[InkVertex], color: UInt32, layer: Int = 0, filled: Bool = False):
        self.points = points^
        self.color = color
        self.hidden = False
        self.filled = filled
        self.placement = -1
        self.curve = -1
        self.layer = layer

    def bounds(self) -> InkBounds:
        if self.curve >= 0:
            return InkBounds.uncullable()  # Requires the owning Studio.
        return fill_bounds(self.points) if self.filled else ink_bounds(self.points)


# Only RGB changes. Each object retains its own alpha, including imported art.
comptime RGB_MASK = UInt32(0xFFFFFF00)
comptime COLOR_UNIFORM = 1
comptime COLOR_MIXED = 2
comptime COLOR_RUNS = 3
comptime COLOR_BUDGET_WORDS = 8*1024*1024


@fieldwise_init
struct ColorEdit(Movable):
    # Sorted slots, (slot, old RGB) pairs, or (first, count, old RGB) runs.
    var words: List[UInt32]
    var stride: Int
    var before: UInt32
    var after: UInt32

    def cost(self) -> Int:
        # Charge small edits for their descriptor and separate allocation too.
        return len(self.words) + 16

    def apply(self, mut marks: List[Mark], reverse: Bool):
        for row in range(0, len(self.words), self.stride):
            var first = Int(self.words[row])
            var count = Int(self.words[row+1]) if self.stride == COLOR_RUNS else 1
            var paint = self.after
            if reverse:
                paint = self.before if self.stride == COLOR_UNIFORM else self.words[row+self.stride-1]
            for slot in range(first, first+count):
                marks[slot].color = paint | (marks[slot].color & 255)


# An append needs no slot payload. Each erase owns a nonempty consecutive
# span of slots in the flat history. No geometry is copied for either edit.
comptime APPEND_MARK = 0
comptime EDIT_POINT = -1
comptime EDIT_LAYER = -2
comptime MOVE_MARKS = -3
comptime EDIT_KNOT = -4
comptime SPLIT_SEGMENT = -5
comptime RECOLOR_MARKS = -6
# Grouped appends use a disjoint negative range. Positive counts are erasures.
comptime APPEND_GROUP = -64
comptime CURVE_TOLERANCE = 0.05
comptime MAX_PATH_KNOTS = 4096
comptime MAX_PATH_SAMPLES = 32768
comptime MAX_DOCUMENT_KNOTS = 1 << 20
comptime MAX_LAYERS = 64
# Leave editing headroom on a million-object page. File byte limits apply separately.
comptime MAX_DRAWING_MARKS = 1 << 20
comptime VISIBILITY_BUDGET = 32*1024*1024


@fieldwise_init
struct LayerStyle(ImplicitlyCopyable, Equatable):
    var visible: Bool
    var locked: Bool
    var opacity: Int


struct Layer(Movable):
    var style: LayerStyle
    var slots: List[Int]
    var erased: Int
    var visibility: PaintVisibility

    def __init__(out self, style: LayerStyle):
        self.style = style
        self.slots = List[Int]()
        self.erased = 0
        self.visibility = PaintVisibility(VISIBILITY_BUDGET)


@fieldwise_init
struct LayerEdit(ImplicitlyCopyable):
    var index: Int
    var added: Bool
    var before: LayerStyle
    var after: LayerStyle


@fieldwise_init
struct PointEdit(ImplicitlyCopyable):
    var slot: Int
    var index: Int
    var before: InkVertex
    var after: InkVertex


@fieldwise_init
struct Translation(ImplicitlyCopyable, Equatable):
    var x: Float64
    var y: Float64

    def apply(self, p: InkVertex) -> InkVertex:
        return InkVertex(p.x+self.x, p.y+self.y, p.width)


@fieldwise_init
struct Placement(ImplicitlyCopyable):
    var slot: Int32
    var previous: Int32
    var offset: Translation


@fieldwise_init
struct MoveEdit(ImplicitlyCopyable):
    var first: Int
    var stop: Int


@fieldwise_init
struct KnotEdit(ImplicitlyCopyable):
    var slot: Int
    var index: Int
    var before: BezierKnot
    var after: BezierKnot


@fieldwise_init
struct SegmentEdit(ImplicitlyCopyable):
    var slot: Int
    var segment: Int
    var left: BezierKnot
    var right: BezierKnot


def curve_samples(path: BezierPath, width: Float64) raises -> List[InkVertex]:
    # Samples feed only the spatial tests. Rendering and SVG use the cubics.
    if (not 2 <= path.count() <= MAX_PATH_KNOTS or not (width > 0 and width <= 1e6)):
        raise Error("Invalid pen path")
    return flatten_bezier(path, Float64(CURVE_TOLERANCE), 1, width, MAX_PATH_SAMPLES)


@fieldwise_init
struct CurveInfo(ImplicitlyCopyable):
    var width: Float64
    var samples: Int
    var bounds: InkBounds


def measure_curve(path: BezierPath, width: Float64, filled: Bool) raises -> CurveInfo:
    # Keep the per-path work ceiling and validate the exact hit-test geometry
    # before publication. Never retain the tessellation in the document.
    if filled and not bezier_fill_valid(path):
        raise Error("Path has no fillable area")
    var samples = curve_samples(path, width)
    return CurveInfo(width, len(samples), bezier_bounds(path, 0 if filled else width))


struct Studio(Movable):
    var marks: List[Mark]
    var undone: List[Mark]
    var curves: List[BezierPath]
    var curve_info: List[CurveInfo]
    var curve_knots_used: Int
    var curve_samples_used: Int
    var knot_edits: List[KnotEdit]
    var knot_cursor: Int
    var splits: List[SegmentEdit]
    var split_cursor: Int
    var layers: List[Layer]
    var current_layer: Int
    var visibility_bytes: Int
    var layer_edits: List[LayerEdit]
    var layer_cursor: Int
    var colors: List[ColorEdit]
    var color_cursor: Int
    var color_cost: Int
    var history: List[Int]
    var slots: List[Int]
    var cursor: Int
    var edits: List[PointEdit]
    var edit_cursor: Int
    var placements: List[Placement]
    var moves: List[MoveEdit]
    var move_cursor: Int
    var hidden_count: Int
    var live: LiveInk
    var active: Bool
    var color: UInt32
    var diameter: Float64
    var smooth: Float64
    var tip: BrushTip
    var revision: UInt64

    def __init__(out self):
        self.marks = List[Mark]()
        self.undone = List[Mark]()
        self.curves = List[BezierPath]()
        self.curve_info = List[CurveInfo]()
        self.curve_knots_used = 0
        self.curve_samples_used = 0
        self.knot_edits = List[KnotEdit]()
        self.knot_cursor = 0
        self.splits = List[SegmentEdit]()
        self.split_cursor = 0
        self.layers = List[Layer]()
        self.layers.append(Layer(LayerStyle(True, False, 100)))
        self.current_layer = 0
        self.visibility_bytes = 0
        self.layer_edits = List[LayerEdit]()
        self.layer_cursor = 0
        self.colors = List[ColorEdit]()
        self.color_cursor = 0
        self.color_cost = 0
        self.history = List[Int]()
        self.slots = List[Int]()
        self.cursor = 0
        self.edits = List[PointEdit]()
        self.edit_cursor = 0
        self.placements = List[Placement]()
        self.moves = List[MoveEdit]()
        self.move_cursor = 0
        self.hidden_count = 0
        self.live = LiveInk()
        self.active = False
        self.color = 0x202332FF
        self.diameter = 6
        self.tip = BrushTip.ROUND
        self.smooth = 0
        self.revision = 0

    def start(mut self, sample: InkSample) -> Bool:
        if self.active or not self.editable(self.current_layer) or not sample.valid():
            return False
        self.live.brush = InkBrush(self.diameter, self.diameter * 0.1, self.tip, self.smooth)
        self.live.begin()
        self.active = self.live.append(sample)
        return self.active

    def cancel(mut self):
        self.live.cancel()
        self.active = False

    def commit(mut self, filled: Bool = False):
        if not self.active:
            return
        self.live.finish()
        var points = List[InkVertex]()
        swap(points, self.live.points)
        self.active = False
        self.append_mark(Mark(points^, self.color, self.current_layer, filled))
        self.live = LiveInk()

    def visible_count(self) -> Int:
        var n = 0
        for i in range(len(self.layers)):
            ref layer = self.layers[i]
            if layer.style.visible:
                n += len(layer.slots)-layer.erased
        return n

    def editable(self, layer: Int) -> Bool:
        return (0 <= layer < len(self.layers) and self.layers[layer].style.visible
                and not self.layers[layer].style.locked)

    def can_touch(self, slot: Int) -> Bool:
        return (0 <= slot < len(self.marks) and not self.marks[slot].hidden
                and self.marks[slot].layer == self.current_layer and self.editable(self.current_layer))

    def change_layer(mut self, index: Int, style: LayerStyle) -> Bool:
        if (self.active or index < 0 or index >= MAX_LAYERS or index > len(self.layers)
                or style.opacity < 1 or style.opacity > 100):
            return False
        var added = index == len(self.layers)
        var before = style if added else self.layers[index].style
        if not added and before == style:
            return False
        self._record(EDIT_LAYER)
        self.layer_edits.append(LayerEdit(index, added, before, style))
        self.layer_cursor += 1
        if added:
            self.layers.append(Layer(style))
        else:
            self.layers[index].style = style
        self.current_layer = index
        return True

    def can_redo(self) -> Bool:
        return self.cursor < len(self.history)

    def _record(mut self, operation: Int):
        while len(self.history) > self.cursor:
            _ = self.history.pop()
        while len(self.slots) > self.hidden_count:
            _ = self.slots.pop()
        while len(self.edits) > self.edit_cursor:
            _ = self.edits.pop()
        while len(self.layer_edits) > self.layer_cursor:
            _ = self.layer_edits.pop()
        if self.move_cursor < len(self.moves):
            var stop = self.moves[self.move_cursor].first
            while len(self.placements) > stop:
                _ = self.placements.pop()
            while len(self.moves) > self.move_cursor:
                _ = self.moves.pop()
        while len(self.colors) > self.color_cursor:
            _ = self.colors.pop()
        while len(self.splits) > self.split_cursor:
            _ = self.splits.pop()
        while len(self.knot_edits) > self.knot_cursor:
            _ = self.knot_edits.pop()
        # Undone appends are ordered newest first, just like the path table tail.
        for i in range(len(self.undone)):
            if self.undone[i].curve >= 0:
                _ = self.curves.pop()
                _ = self.curve_info.pop()
        self.undone.clear()
        self.history.append(operation)
        self.cursor += 1
        self.revision += 1

    def offset(self, slot: Int) -> Translation:
        var row = Int(self.marks[slot].placement)
        return self.placements[row].offset if row >= 0 else Translation(0, 0)

    def local_bounds(self, mark: Mark) -> InkBounds:
        return self.curve_info[Int(mark.curve)].bounds if mark.curve >= 0 else mark.bounds()

    def bounds(self, slot: Int) -> InkBounds:
        var box = self.local_bounds(self.marks[slot])
        var delta = self.offset(slot)
        return InkBounds(box.x0+delta.x, box.y0+delta.y, box.x1+delta.x, box.y1+delta.y)

    def move_marks(mut self, slots: List[Int], dx: Float64, dy: Float64) -> Bool:
        """Record only changed placements. Author vertices stay bit-identical."""
        if (self.active or not len(slots) or (dx == 0 and dy == 0)
                or len(self.placements)+len(slots) > 2147483647):
            return False
        var prior = -1
        for slot in slots:
            if slot <= prior or slot > 2147483647 or not self.can_touch(slot):
                return False
            var pos = self.offset(slot)
            if not (abs(pos.x+dx) <= 1e10 and abs(pos.y+dy) <= 1e10):
                return False
            prior = slot
        self._record(MOVE_MARKS)
        var first = len(self.placements)
        for slot in slots:
            var old = self.offset(slot)
            var current = Translation(old.x+dx, old.y+dy)
            self.placements.append(Placement(Int32(slot), self.marks[slot].placement, current))
            self.marks[slot].placement = Int32(len(self.placements)-1)
            self.refresh_bounds(slot)
        self.moves.append(MoveEdit(first, len(self.placements)))
        self.move_cursor += 1
        return True

    def recolor(mut self, slots: List[Int], rgba: UInt32) -> Bool:
        """A whole selected set gets one undo step. No-op and invalid edits preserve redo."""
        if self.active or not len(slots) or len(slots) > MAX_DRAWING_MARKS:
            return False
        var after = rgba & RGB_MASK
        var previous = -1
        var last = -2
        var last_rgb = UInt32(0)
        var before = UInt32(0)
        var changed = 0
        var runs = 0
        var uniform = True
        for slot in slots:
            if slot <= previous or not self.can_touch(slot):
                return False
            previous = slot
            var old = self.marks[slot].color & RGB_MASK
            if old == after:
                continue
            if not changed:
                before = old
            elif old != before:
                uniform = False
            if slot != last+1 or old != last_rgb:
                runs += 1
            last = slot
            last_rgb = old
            changed += 1
        if not changed:
            return False
        var stride = COLOR_UNIFORM if uniform else COLOR_MIXED
        if runs*COLOR_RUNS < changed*stride:
            stride = COLOR_RUNS
        var size = stride*(runs if stride == COLOR_RUNS else changed)
        if self.color_cost + size + 16 > COLOR_BUDGET_WORDS:
            return False
        var words = List[UInt32](capacity=size)
        last = -2
        for slot in slots:
            var old = self.marks[slot].color & RGB_MASK
            if old == after:
                continue
            if stride == COLOR_RUNS and slot == last+1 and old == last_rgb:
                words[len(words)-2] += 1
            else:
                words.append(UInt32(slot))
                if stride == COLOR_RUNS:
                    words.append(1)
                if stride != COLOR_UNIFORM:
                    words.append(old)
            last = slot
            last_rgb = old
        var change = ColorEdit(words^, stride, before, after)
        self._record(RECOLOR_MARKS)
        self.color_cost += change.cost()
        self.color_cursor += 1
        change.apply(self.marks, False)
        self.colors.append(change^)
        return True

    def append_group(mut self, var stage: Self, layer: Int) raises:
        """Publish an isolated, validated batch of author geometry as one edit."""
        var n = len(stage.marks)
        if (not n or self.active or not self.editable(layer)
                or len(self.marks)+n > MAX_DRAWING_MARKS
                or self.curve_knots_used+stage.curve_knots_used > MAX_DOCUMENT_KNOTS):
            raise Error("Drawing cannot accept this group")
        var curves = 0
        for i in range(n):
            ref mark = stage.marks[i]
            if mark.layer != 0 or mark.hidden or mark.placement >= 0:
                raise Error("Group must contain unplaced source marks")
            if mark.curve >= 0:
                if Int(mark.curve) != curves:
                    raise Error("Unexpected group path order")
                curves += 1
        if curves != len(stage.curves) or curves != len(stage.curve_info):
            raise Error("Invalid group path count")
        self._record(APPEND_GROUP-n)
        self.current_layer = layer
        self.curve_samples_used += stage.curve_samples_used
        self.curve_knots_used += stage.curve_knots_used
        var info_in = List[CurveInfo]()
        swap(info_in, stage.curve_info)
        self.curve_info.extend(info_in^)
        for i in range(n):
            ref mark = stage.marks[i]
            mark.layer = layer
            if mark.curve >= 0:
                mark.curve += Int32(len(self.curves))
            self._index_append(mark, i)
        var curves_in = List[BezierPath]()
        var marks_in = List[Mark]()
        swap(curves_in, stage.curves)
        swap(marks_in, stage.marks)
        self.curves.extend(curves_in^)
        self.marks.extend(marks_in^)

    def append_mark(mut self, var mark: Mark):
        self._record(APPEND_MARK)
        self._index_append(mark)
        self.marks.append(mark^)

    def append_curve(mut self, var path: BezierPath, color: UInt32, width: Float64,
                     layer: Int, record: Bool = True, filled: Bool = False) raises:
        if (not 0 <= layer < len(self.layers) or len(self.marks) >= MAX_DRAWING_MARKS
                or self.curve_knots_used + path.count() > MAX_DOCUMENT_KNOTS):
            raise Error("Pen drawing capacity exceeded")
        var info = measure_curve(path, width, filled)
        if record:
            self._record(APPEND_MARK)
        self.curve_knots_used += path.count()
        self.curve_samples_used += info.samples
        var mark = Mark(List[InkVertex](), color, layer, filled)
        mark.curve = Int32(len(self.curves))
        self.curve_info.append(info)
        self.curves.append(path^)
        self._index_append(mark)
        self.marks.append(mark^)

    def _apply_split(mut self, change: SegmentEdit, reverse: Bool) -> Bool:
        var slot = change.slot
        var row = Int(self.marks[slot].curve)
        ref original = self.curves[row]
        # Stage only this bounded path. Undo restores the original author bits,
        # even after intervening handle drags have changed the path revision.
        var path = BezierPath(MAX_PATH_KNOTS)
        path._knots = original._knots.copy()
        path.closed = original.closed
        path.revision = original.revision
        var i = change.segment
        try:
            if reverse:
                if not path.delete_knot(i+1, False):
                    return False
                path._knots[i] = change.left
                path._knots[(i+1)%path.count()] = change.right
            else:
                _ = path.split(i, 0.5)
            var info = measure_curve(path, self.curve_info[row].width, self.marks[slot].filled)
            var used = self.curve_knots_used - original.count() + path.count()
            if used > MAX_DOCUMENT_KNOTS:
                return False
            self.curve_samples_used += info.samples - self.curve_info[row].samples
            self.curve_knots_used = used
            self.curve_info[row] = info
            self.curves[row] = path^
            self.refresh_bounds(slot)
            return True
        except:
            return False

    def split_segment(mut self, slot: Int, segment: Int) -> Bool:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0):
            return False
        ref path = self.curves[Int(self.marks[slot].curve)]
        if not 0 <= segment < path.segment_count() or path.count() >= MAX_PATH_KNOTS:
            return False
        var change = SegmentEdit(slot, segment, path._knots[segment], path._knots[(segment+1)%path.count()])
        if not self._apply_split(change, False):
            return False
        self._record(SPLIT_SEGMENT)
        self.splits.append(change)
        self.split_cursor += 1
        return True

    def _replace_knot(mut self, slot: Int, index: Int, knot: BezierKnot) -> Bool:
        var row = Int(self.marks[slot].curve)
        ref path = self.curves[row]
        var old = path._knots[index]
        path._knots[index] = knot
        try:
            var info = measure_curve(path, self.curve_info[row].width, self.marks[slot].filled)
            self.curve_samples_used += info.samples - self.curve_info[row].samples
            self.curve_info[row] = info
        except:
            path._knots[index] = old
            return False
        path.revision += 1
        self.refresh_bounds(slot)
        return True

    def edit_knot(mut self, slot: Int, index: Int, after: BezierKnot) -> Bool:
        if (self.active or not 0 <= slot < len(self.marks) or not after.valid()
                or self.marks[slot].hidden or not self.editable(self.marks[slot].layer)):
            return False
        var row = Int(self.marks[slot].curve)
        if row < 0 or not 0 <= index < self.curves[row].count():
            return False
        var before = self.curves[row]._knots[index]
        if before == after or not self._replace_knot(slot, index, after):
            return False
        self._record(EDIT_KNOT)
        self.knot_edits.append(KnotEdit(slot, index, before, after))
        self.knot_cursor += 1
        return True

    def release_visibility(mut self):
        """Drop only reconstructible bounds. The live drawing and history stay intact."""
        for i in range(len(self.layers)):
            self.layers[i].visibility.release()
        self.visibility_bytes = 0

    def _index_append(mut self, mark: Mark, offset: Int = 0):
        ref layer = self.layers[mark.layer]
        ref cache = layer.visibility
        if cache.count() == len(layer.slots):
            var held = cache.retained_bytes()
            var limit = VISIBILITY_BUDGET - self.visibility_bytes + held
            _ = cache.append(self.local_bounds(mark), limit)
            self.visibility_bytes += cache.retained_bytes() - held
        layer.slots.append(len(self.marks)+offset)

    def refresh_bounds(mut self, slot: Int, transient: Bool = False):
        ref mark = self.marks[slot]
        ref layer = self.layers[mark.layer]
        var pos = paint_position(layer.slots, slot)
        if 0 <= pos < layer.visibility.count():
            if transient:
                _ = layer.visibility.invalidate(pos)
            else:
                var box = self.local_bounds(mark)
                var delta = self.offset(slot)
                _ = layer.visibility.update(pos, InkBounds(box.x0+delta.x, box.y0+delta.y,
                                                            box.x1+delta.x, box.y1+delta.y))

    def edit_point(mut self, slot: Int, index: Int, after: InkVertex) -> Bool:
        if (self.active or slot < 0 or slot >= len(self.marks)
                or self.marks[slot].hidden or not self.editable(self.marks[slot].layer)
                or self.marks[slot].curve >= 0 or index < 0 or index >= len(self.marks[slot].points)
                or not (abs(after.x) <= 1e12 and abs(after.y) <= 1e12 and after.width <= 1e6
                        and (after.width > 0 or (after.width == 0 and self.marks[slot].filled)))):
            return False
        var before = self.marks[slot].points[index]
        if before.x == after.x and before.y == after.y and before.width == after.width:
            return False
        if self.marks[slot].filled:
            # Every completed shape must also pass the archive's reopen rules.
            self.marks[slot].points[index] = after
            if not fill_valid(self.marks[slot].points):
                self.marks[slot].points[index] = before
                return False
        self._record(EDIT_POINT)
        self.edits.append(PointEdit(slot, index, before, after))
        self.edit_cursor += 1
        self.marks[slot].points[index] = after
        self.refresh_bounds(slot)
        return True

    def finish_erase(mut self, hits: List[Int]):
        """Caller has hidden each distinct mark as a reversible preview."""
        if not len(hits):
            return
        self._record(len(hits))
        for i in hits:
            self.slots.append(i)
            self.layers[self.marks[i].layer].erased += 1
        self.hidden_count += len(hits)

    def undo(mut self):
        if self.active or self.cursor == 0:
            return
        self.cursor -= 1
        var count = self.history[self.cursor]
        if count == APPEND_MARK or count < APPEND_GROUP:
            var n = 1 if count == APPEND_MARK else APPEND_GROUP-count
            for _ in range(n):
                var layer = self.marks[len(self.marks)-1].layer
                _ = self.layers[layer].slots.pop()
                self.layers[layer].visibility.truncate(len(self.layers[layer].slots))
                if self.marks[len(self.marks)-1].curve >= 0:
                    var row = Int(self.marks[len(self.marks)-1].curve)
                    self.curve_samples_used -= self.curve_info[row].samples
                    self.curve_knots_used -= self.curves[row].count()
                self.undone.append(self.marks.pop())
        elif count == RECOLOR_MARKS:
            self.color_cursor -= 1
            self.colors[self.color_cursor].apply(self.marks, True)
            self.color_cost -= self.colors[self.color_cursor].cost()
        elif count == SPLIT_SEGMENT:
            if not self._apply_split(self.splits[self.split_cursor-1].copy(), True):
                self.cursor += 1
                return
            self.split_cursor -= 1
        elif count == EDIT_KNOT:
            var change = self.knot_edits[self.knot_cursor-1]
            if not self._replace_knot(change.slot, change.index, change.before):
                self.cursor += 1
                return
            self.knot_cursor -= 1
        elif count == MOVE_MARKS:
            self.move_cursor -= 1
            var move = self.moves[self.move_cursor]
            for row in range(move.first, move.stop):
                var entry = self.placements[row]
                self.marks[Int(entry.slot)].placement = entry.previous
                self.refresh_bounds(Int(entry.slot))
        elif count == EDIT_LAYER:
            self.layer_cursor -= 1
            var change = self.layer_edits[self.layer_cursor]
            if change.added:
                self.visibility_bytes -= self.layers[change.index].visibility.retained_bytes()
                _ = self.layers.pop()
            else:
                self.layers[change.index].style = change.before
            self.current_layer = min(change.index, len(self.layers)-1)
        elif count == EDIT_POINT:
            self.edit_cursor -= 1
            var edit = self.edits[self.edit_cursor]
            self.marks[edit.slot].points[edit.index] = edit.before
            self.refresh_bounds(edit.slot)
        else:
            for i in range(self.hidden_count-count, self.hidden_count):
                self.marks[self.slots[i]].hidden = False
                self.layers[self.marks[self.slots[i]].layer].erased -= 1
            self.hidden_count -= count
        self.revision += 1

    def redo(mut self):
        if self.active or not self.can_redo():
            return
        var count = self.history[self.cursor]
        if count == APPEND_MARK or count < APPEND_GROUP:
            var n = 1 if count == APPEND_MARK else APPEND_GROUP-count
            for _ in range(n):
                var mark = self.undone.pop()
                if mark.curve >= 0:
                    self.curve_samples_used += self.curve_info[Int(mark.curve)].samples
                    self.curve_knots_used += self.curves[Int(mark.curve)].count()
                self._index_append(mark)
                self.marks.append(mark^)
        elif count == RECOLOR_MARKS:
            self.colors[self.color_cursor].apply(self.marks, False)
            self.color_cost += self.colors[self.color_cursor].cost()
            self.color_cursor += 1
        elif count == SPLIT_SEGMENT:
            if not self._apply_split(self.splits[self.split_cursor].copy(), False):
                return
            self.split_cursor += 1
        elif count == EDIT_KNOT:
            var change = self.knot_edits[self.knot_cursor]
            if not self._replace_knot(change.slot, change.index, change.after):
                return
            self.knot_cursor += 1
        elif count == MOVE_MARKS:
            var move = self.moves[self.move_cursor]
            for row in range(move.first, move.stop):
                var slot = Int(self.placements[row].slot)
                self.marks[slot].placement = Int32(row)
                self.refresh_bounds(slot)
            self.move_cursor += 1
        elif count == EDIT_LAYER:
            var change = self.layer_edits[self.layer_cursor]
            if change.added:
                self.layers.append(Layer(change.after))
            else:
                self.layers[change.index].style = change.after
            self.current_layer = change.index
            self.layer_cursor += 1
        elif count == EDIT_POINT:
            var edit = self.edits[self.edit_cursor]
            self.marks[edit.slot].points[edit.index] = edit.after
            self.refresh_bounds(edit.slot)
            self.edit_cursor += 1
        else:
            for i in range(self.hidden_count, self.hidden_count+count):
                self.marks[self.slots[i]].hidden = True
                self.layers[self.marks[self.slots[i]].layer].erased += 1
            self.hidden_count += count
        self.cursor += 1
        self.revision += 1


def _xy(v: InkVertex) -> String:
    return String(v.x, " ", v.y)


def _svg_mark(mut out_svg: String, mark: Mark):
    var color = mark.color
    var rgb = String("rgb(", color >> 24, ",", (color >> 16) & 255, ",", (color >> 8) & 255, ")")
    if (color & 255) != 255:
        rgb += String('" opacity="',Float64(color & 255)/255)
    var uniform = True
    ref points = mark.points
    var first = points[0]
    for p in points:
        if p.width != first.width:
            uniform = False
            break
    if mark.filled:
        out_svg += String('<path fill="', rgb, '" d="M', _xy(first))
        for i in range(1, len(points)):
            out_svg += String(" L", _xy(points[i]))
        out_svg += 'Z"/>\n'
        return
    if uniform and len(points) > 1:
        out_svg += String('<path fill="none" stroke="', rgb, '" stroke-width="', first.width,
                          '" stroke-linejoin="round" stroke-linecap="round" d="M', _xy(first))
        for i in range(1, len(points)):
            out_svg += String(" L", _xy(points[i]))
        out_svg += '"/>\n'
        return
    # A single nonzero path, all contours clockwise in page coordinates.
    out_svg += String('<path fill="', rgb, '" d="')
    for i in range(len(points)):
        var v = points[i]
        var r = v.width / 2
        if i > 0:
            var q = ink_quad(points[i-1], v)
            out_svg += String("M", _xy(q.a), " L", _xy(q.b), " ", _xy(q.c), " ", _xy(q.d), "Z")
        out_svg += String("M", v.x-r, " ", v.y, "a", r, " ", r, " 0 1 1 ", v.width, " 0a",
                          r, " ", r, " 0 1 1 ", -v.width, " 0Z")
    out_svg += '"/>\n'


def plain_svg(studio: Studio, width: Float64, height: Float64) -> String:
    """Plain interchange SVG. Predicted, active and undone marks are excluded."""
    var result = String('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ',
                        width, " ", height, '">\n')
    for i in range(len(studio.layers)):
        ref layer = studio.layers[i]
        if not layer.style.visible:
            continue
        var grouped = len(studio.layers) > 1 or layer.style.opacity != 100
        if grouped:
            result += String('<g opacity="',Float64(layer.style.opacity)/100,'">\n')
        for slot in layer.slots:
            if not studio.marks[slot].hidden:
                var delta = studio.offset(slot)
                if delta.x != 0 or delta.y != 0:
                    result += String('<g transform="translate(',delta.x,' ',delta.y,')">')
                _svg_mark(result, studio.marks[slot])
                if delta.x != 0 or delta.y != 0:
                    result += "</g>\n"
        if grouped:
            result += "</g>\n"
    result += "</svg>\n"
    return result^
