"""An editable stroke list. Only the active stroke needs preview geometry."""
from std.sys import size_of
from std.collections import List
from .bezier import BezierSvgCursor
from .svg_stream import SvgByteSink, SvgStream, SvgMarkCursor
from .svg_pixels import SvgPixels, pixel_extent
from .layer_slots import LayerSlots
from .visibility import InkBounds, PaintVisibility, ink_bounds, paint_position, VISIBILITY_BLOCK
from .fill import fill_bounds, fill_valid
from .bezier import BezierPath, BezierKnot, BezierKind, flatten_bezier, bezier_fill_valid, bezier_bounds
from .stacking import Depth, StackEdit, STACK_LIMIT, STACK_HISTORY_WORDS, plan_stack
from .gradient import Gradient, Gradients
from . import palette as swatch
from .palette import Palette, MAX_SWATCHES, SWATCH_BITS, PALETTE_SLICE, RGB_BITS
from .trim import Span as TrimSpan
from .trim import trim_ink, Gap, surviving_sections, MAX_CUTS, CUT_SAMPLES
from .reduce import selected_ink
from .widths import WidthEdit, WidthSplit, refine_widths, WIDTH_LIMIT, WIDTH_HISTORY
from .outline import OUTLINE_POINTS, OUTLINE_EDGES, stroke_outline
from .parallel import MAX_PARALLEL, JoinStyle
from .markers import Markers
from .stroke_style import CapStyle, StrokeSide, StrokeStyle, styled_outline
from .offset import MAX_OFFSET_KNOTS
from .polygon import _MAX_COORD
from .offset import parallel_path
from .knife import MAX_SOURCE, MAX_PIECES, MAX_RESULT
from .corners import corners, CornerSpec
from .faces import Faces, Division
from .boolean import validate_boundary
from .boolean import BooleanOp, MAX_BOOLEAN_VERTICES, MAX_BOOLEAN_INPUT, combine_polygons, curved
from .curve_mix import combine_curves
from .contours import cut, connect, nearest_ends, oriented, shifted
from .reshape import PathPatch, PathChange
from .saved_selections import SavedSelections
from moxi.pixel_channel import ChannelRef
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_mask_paint import MaskDelta, MaskPaint
from moxi.pixel_effects import LayerEffects
from moxi.pixel_mask import LayerMask
from moxi.pixel_tiles import PixelPlane, PixelPatch, MAX_SIDE, PixelTransfer
from moxi.compositing import BlendMode
from .ink import InkBrush, InkSample, InkVertex, LiveInk, BrushTip, LINEAR_PRESSURE, ink_quad, copy_vertices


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


struct MarkTable(Movable, Sized):
    """Own movable rows in slot order. Only the directory grows past a page."""
    comptime SHIFT = 12
    comptime PAGE = 1 << Self.SHIFT

    var _pages: List[List[Mark]]
    var _count: Int

    def __init__(out self):
        self._pages = List[List[Mark]]()
        self._count = 0

    def __len__(self) -> Int:
        return self._count

    @always_inline
    def __getitem__[o: Origin](ref[o] self, i: Int) -> ref[self._pages[0][0]] Mark:
        return self._pages[i >> Self.SHIFT][i & (Self.PAGE-1)]

    def __setitem__(mut self, i: Int, var row: Mark):
        self._pages[i >> Self.SHIFT][i & (Self.PAGE-1)] = row^

    def storage_identity(self) -> Int:
        # Only for comparing live owners alongside revision and length.
        return Int(self._pages[0].unsafe_ptr()) if len(self._pages) else 0

    def capacity(self) -> Int:
        if not len(self._pages):
            return 0
        var last = len(self._pages)-1
        return last*Self.PAGE+self._pages[last].capacity()

    def retained_bytes(self) -> Int:
        return self.capacity()*size_of[Mark]()+self._pages.capacity()*size_of[List[Mark]]()

    def reserve(mut self, count: Int):
        if count <= self.capacity():
            return
        var end = (count+Self.PAGE-1) >> Self.SHIFT
        self._pages.reserve(end)
        if not len(self._pages):
            self._pages.append(List[Mark]())
        self._pages[0].reserve(min(count,Self.PAGE))
        while len(self._pages) < end:
            self._pages.append(List[Mark](capacity=Self.PAGE))

    @always_inline
    def append(mut self, var row: Mark):
        var i = self._count >> Self.SHIFT
        if i == len(self._pages):
            self._pages.append(List[Mark](capacity=Self.PAGE if i else 1))
        ref page = self._pages[i]
        # A non-power-of-two reservation must not grow past the page size.
        if not i and len(page) == page.capacity() and len(page) > Self.PAGE//2:
            page.reserve(Self.PAGE)
        page.append(row^)
        self._count += 1

    def pop(mut self) -> Mark:
        self._count -= 1
        var i = self._count >> Self.SHIFT
        # Retain one empty page only while sitting on the boundary. Redo
        # can put the mark back without allocating. No removed rows survive.
        while len(self._pages) > i+1:
            _ = self._pages.pop()
        return self._pages[i].pop()

    def clear(mut self):
        if self._count:
            self._pages.clear()
            self._count = 0

    def transfer(mut self, mut source: Self):
        if not self._count:
            swap(self,source)
            return
        var pages = List[List[Mark]]()
        swap(pages,source._pages)
        source._count = 0
        for var page in pages^:
            if self._count == len(self._pages)*Self.PAGE and len(page) == Self.PAGE:
                self._pages.append(page^)
                self._count += Self.PAGE
            else:
                for var row in page^:
                    self.append(row^)

    def history_capacity(self) -> Int:
        return self.capacity() if len(self._pages) == 1 else self._count

    def take_history(mut self) -> List[Mark]:
        # Geometry edits retain a flat list. Preflight its capacity before
        # committing. Most edits can simply move their single buffer.
        if len(self._pages) == 1:
            self._count = 0
            return self._pages.pop()
        var rows = List[Mark](capacity=self._count)
        var pages = List[List[Mark]]()
        swap(pages,self._pages)
        self._count = 0
        for var page in pages^:
            rows.extend(page^)
        return rows^


# Only RGB changes. Each object retains its own alpha, including imported art.
comptime RGB_MASK = RGB_BITS
# Limit undo/redo to two visited slots per change unless only packing fits.
comptime DENSE_VISIT_LIMIT = 2
comptime COLOR_DENSE = -2
comptime COLOR_PAINTS = -1
comptime COLOR_PALETTE = 0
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

    @always_inline
    def _paint(self, rows: UInt64, color: UInt32, reverse: Bool) -> UInt32:
        var index = Int(rows & swatch.ROW_MASK)
        if not index:
            return color
        return self.words[2*(index-1)+Int(not reverse)] | (color & 255)

    def apply(self, mut marks: MarkTable, mut info: List[CurveInfo], mut gradients: Gradients, reverse: Bool):
        if self.stride == COLOR_DENSE:
            # Palette pairs, first slot, then row indices in ascending slot order.
            # Include unchanged rows. Every slot retains its original alpha.
            var head = Int(self.before)
            var slot = Int(self.words[head])
            var stop = slot+Int(self.after)
            var bits = swatch.row_width(head//2)
            var mask = UInt32((1 << bits)-1)
            var group = 32//bits
            for j in range(head+1,len(self.words)):
                var packed = self.words[j]
                for _ in range(min(group,stop-slot)):
                    var index = 2*Int(packed & mask)+Int(not reverse)
                    marks[slot].color = self.words[index] | (marks[slot].color & 255)
                    packed >>= UInt32(bits)
                    slot += 1
            return
        if self.stride == COLOR_PALETTE:
            for i in range(Int(self.before),len(self.words)):
                var key = self.words[i]
                var target = Int(key >> swatch.SLOT_SHIFT)
                var index = 2*Int(key & (MAX_SWATCHES-1))
                marks[target].color = self.words[index+Int(not reverse)] | (marks[target].color & 255)
            return
        if self.stride == COLOR_PAINTS:
            var row = Int(self.before)
            while row < len(self.words):
                var packed = self.words[row]
                row += 1
                if packed & swatch.GROUP:
                    var grouped_slot = Int(packed & swatch.SLOT_MASK)
                    var rows = (UInt64((packed ^ swatch.GROUP) >> swatch.SLOT_BITS) << 32) | UInt64(self.words[row])
                    row += 1
                    var path = Int(marks[grouped_slot].curve)
                    marks[grouped_slot].color = self._paint(rows,marks[grouped_slot].color,reverse)
                    rows >>= swatch.ROW_BITS
                    info[path].outline = self._paint(rows,info[path].outline,reverse)
                    rows >>= swatch.ROW_BITS
                    if rows:
                        var gradient = gradients.get(path)
                        gradient.end = self._paint(rows,gradient.end,reverse)
                        rows >>= swatch.ROW_BITS
                        var j = 0
                        while rows:
                            gradient.stops.colors[j] = self._paint(rows,gradient.stops.colors[j],reverse)
                            rows >>= swatch.ROW_BITS
                            j += 1
                        gradients.put(path,gradient)
                    continue
                var slot = Int(packed >> swatch.SLOT_SHIFT)
                var part = Int(packed >> SWATCH_BITS) & ((1 << swatch.PART_BITS)-1)
                var pair = 2*Int(packed & (MAX_SWATCHES-1))
                var paint = self.words[pair+Int(not reverse)]
                if part == swatch.MAIN:
                    marks[slot].color = paint | (marks[slot].color & 255)
                    continue
                var curve = Int(marks[slot].curve)
                if part == swatch.BORDER:
                    info[curve].outline = paint | (info[curve].outline & 255)
                else:
                    var ramp = gradients.get(curve)
                    if part == swatch.END:
                        ramp.end = paint | 255
                    else:
                        ramp.stops.colors[part-swatch.INTERIOR] = paint | 255
                    gradients.put(curve,ramp)
            return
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
# Bottom-of-layer and interior underpainting both fit a full bucket.
# These are in-memory tags. The journal stores placement and size separately.
comptime SET_MASK = -32
comptime TOGGLE_MASK = -33
comptime APPLY_MASK = -34
comptime INVERT_MASK = -35
comptime PAINT_MASK = -36
comptime EDIT_SELECTION = -37
comptime EDIT_EFFECTS = -38
comptime BAKE_EFFECTS = -39
comptime BEHIND_GROUP = BAKE_EFFECTS
comptime MAX_UNDERPAINT = 64
comptime ADD_PIXELS = -27
comptime REPLACE_PIXELS = -31
comptime DUPLICATE_PIXELS = -30
comptime MOVE_PIXELS = -29
comptime EDIT_PIXELS = -28
comptime PIXEL_BUDGET = 64*1024*1024
comptime EDIT_CLIP = -26
comptime MAX_CLIP_KNOTS = 1024
comptime CLIP_HISTORY_KNOTS = 65536
comptime TRANSFER_MARKS = -25
comptime CUT_INK = -14
comptime TRIM_SPLIT = -13
comptime EDIT_STACK = -12
comptime EDIT_PAINT = -11
comptime MAX_PAINT_EDITS = 65536
comptime EDIT_GEOMETRY = -10
comptime GEOMETRY_HISTORY_BYTES = 16*1024*1024
comptime EDIT_CONTOUR = -9
comptime CONTOUR_HISTORY = 262144  # Knot capacity plus entry overhead.
comptime EDIT_WIDTHS = -8
comptime PATCH_PATH = -7
comptime EDIT_KNOT = -4
comptime SPLIT_SEGMENT = -5
comptime RECOLOR_MARKS = -6
# Grouped appends use a disjoint negative range. Positive counts are erasures.
comptime APPEND_GROUP = BEHIND_GROUP-MAX_UNDERPAINT
comptime CURVE_TOLERANCE = 0.05
comptime MAX_PATH_KNOTS = 4096
comptime MAX_PATH_SAMPLES = 32768
comptime MAX_DOCUMENT_KNOTS = 1 << 20
comptime MAX_LAYERS = 64
# Leave editing headroom on a million-object page. File byte limits apply separately.
comptime MAX_DRAWING_MARKS = 1 << 20
# A tail append uses at most MAX_DRAWING_MARKS negative codes. Below
# them pack the insertion position and group size in one Int.
comptime INSERT_GROUP = APPEND_GROUP-MAX_DRAWING_MARKS
# A brush replaces one visible guide with up to 256 expanded marks.
# As with Draw Behind, the recorded position is local to its layer.
comptime BRUSH_MARKS = 256
comptime BRUSH_GROUP = INSERT_GROUP-MAX_DRAWING_MARKS*MAX_UNDERPAINT
comptime VISIBILITY_BUDGET = 32*1024*1024


struct LayerOrder(ImplicitlyCopyable):
    """Bottom-to-top permutation of stable IDs. Unused positions stay identity."""
    var ids: SIMD[DType.uint8,MAX_LAYERS]

    def __init__(out self):
        self.ids = 0
        for i in range(MAX_LAYERS):
            self.ids[i] = UInt8(i)

    def at(self, position: Int) -> Int:
        return Int(self.ids[position])

    def position(self, layer: Int) -> Int:
        for i in range(MAX_LAYERS):
            if self.at(i) == layer:
                return i
        return -1

    def changed(self, count: Int) -> Bool:
        for i in range(count):
            if self.at(i) != i:
                return True
        return False

    def validate(self, count: Int) raises:
        var seen = UInt64(0)
        for i in range(MAX_LAYERS):
            var j = self.at(i)
            if (j >= count if i < count else j != i):
                raise Error("Layer order outside document")
            var bit = UInt64(1) << UInt64(j)
            if seen & bit:
                raise Error("Duplicate layer in order")
            seen |= bit

    def _move(mut self, old: Int, target: Int):
        var layer = self.ids[old]
        var i = old
        while i != target:
            var j = i+1 if old < target else i-1
            self.ids[i] = self.ids[j]
            i = j
        self.ids[target] = layer


def _appended(count: Int) -> Bool:
    return count == APPEND_MARK or count < BEHIND_GROUP


def _group_position(count: Int) -> Tuple[Int,Int]:
    # Negative position denotes a plain tail append, with no rotation.
    if count < BRUSH_GROUP:
        var code = BRUSH_GROUP-count-1
        return (1+code//BRUSH_MARKS,1+code%BRUSH_MARKS)
    if count < INSERT_GROUP:
        var code = INSERT_GROUP-count-1
        return (1+code//MAX_UNDERPAINT,1+code%MAX_UNDERPAINT)
    if count < APPEND_GROUP:
        return (-1,APPEND_GROUP-count)
    if count == APPEND_MARK:
        return (-1,1)
    return (0,BEHIND_GROUP-count)


struct LayerStyle(ImplicitlyCopyable, Equatable):
    var visible: Bool
    var locked: Bool
    var opacity: Int
    var mode: BlendMode
    var alpha_locked: Bool

    def __init__(out self, visible: Bool, locked: Bool, opacity: Int,
                 mode: BlendMode = BlendMode.NORMAL, alpha_locked: Bool = False):
        self.visible = visible
        self.locked = locked
        self.opacity = opacity
        self.mode = mode
        self.alpha_locked = alpha_locked

    def grouped(self) -> Bool:
        return self.opacity < 100 or self.mode != BlendMode.NORMAL


@fieldwise_init
struct PixelOrigin(ImplicitlyCopyable, Equatable):
    """Integer page coordinates of the top left pixel, independent of the tile grid."""
    var x: Int
    var y: Int

    def valid(self) -> Bool:
        return -MAX_SIDE <= self.x <= MAX_SIDE and -MAX_SIDE <= self.y <= MAX_SIDE


@fieldwise_init
struct PixelEdit(ImplicitlyCopyable):
    var layer: Int
    var alternate: PixelOrigin


struct Layer(Movable):
    # Vector layers have no plane. A plane index stays stable across reorder.
    var pixel_name: String
    var origin: PixelOrigin
    var plane: Int
    var boundary: BezierPath
    var style: LayerStyle
    var slots: LayerSlots
    var erased: Int
    var visibility: PaintVisibility

    def __init__(out self, style: LayerStyle):
        self.pixel_name = String()
        self.origin = PixelOrigin(0,0)
        self.plane = -1
        self.boundary = BezierPath()
        self.style = style
        self.slots = LayerSlots()
        self.erased = 0
        self.visibility = PaintVisibility(VISIBILITY_BUDGET)

    def paint_count(self) -> Int:
        """Number of cache positions. A pixel plane composites as one unit."""
        return 1 if self.plane >= 0 else len(self.slots)


@fieldwise_init
struct ClipEdit(Movable):
    var layer: Int
    var source: Int
    var position: Int
    var created: Bool
    var alternate: BezierPath
    var initial_marks: Int


def validate_clip(path: BezierPath) raises:
    if not path.closed or not 2 <= path.count() <= MAX_CLIP_KNOTS:
        raise Error("Need a closed clipping boundary")
    for knot in path._knots:
        if not knot.valid():
            raise Error("Invalid clipping controls")
    _ = measure_curve(path,1,True)


@fieldwise_init
struct LayerTransfer(ImplicitlyCopyable):
    var source: Int
    var target: Int
    var created: Bool
    var count: Int


@fieldwise_init
struct LayerEdit(ImplicitlyCopyable):
    var index: Int
    var added: Bool
    var before: LayerStyle
    var after: LayerStyle
    var source: Int
    var target: Int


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
struct AxisPlacement(ImplicitlyCopyable):
    var slot: Int
    var value: Float64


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
struct PatchEdit(ImplicitlyCopyable):
    var slot: Int
    var before: PathPatch
    var after: PathPatch


@fieldwise_init
struct SegmentEdit(ImplicitlyCopyable):
    var slot: Int
    var segment: Int
    var t: Float64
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
    # MAX_PATH_SAMPLES fits in a 32-bit lane. The optional RGBA shares the
    # original count word, so a drawing pays no extra bytes per mark or curve.
    var _samples: Int32
    var outline: UInt32
    var bounds: InkBounds

    def sample_count(self) -> Int:
        return Int(self._samples)


def measure_curve(path: BezierPath, width: Float64, filled: Bool, outline: UInt32 = 0) raises -> CurveInfo:
    # Keep the per-path work ceiling and validate the exact hit-test geometry
    # before publication. Never retain the tessellation in the document.
    if not 2 <= path.count() <= MAX_PATH_KNOTS or not (width > 0 and width <= 1e6):
        raise Error("Invalid pen path")
    path.validate_loops()
    if outline and (not filled or not path.closed or (outline & 255) == 0):
        raise Error("A border needs a closed fill and visible stroke")
    if filled and not bezier_fill_valid(path):
        raise Error("Path has no fillable area")
    var count = 0
    if path.compound():
        var start = 0
        while start < path.count():
            var part = path.contour(start)
            if filled and not bezier_fill_valid(part):
                raise Error("Degenerate filled subpath")
            var points = flatten_bezier(part,Float64(CURVE_TOLERANCE),1,width,MAX_PATH_SAMPLES-count)
            count += len(points)
            start += part.count()
    else:
        count = len(curve_samples(path,width))
    return CurveInfo(width, Int32(count), outline,
                     bezier_bounds(path, 0 if filled and not outline else width))


struct PathPaint(ImplicitlyCopyable, Equatable):
    var color: UInt32
    var width: Float64
    var filled: Bool
    var outline: UInt32
    var ramp: Gradient

    def __init__(out self, color: UInt32, width: Float64, filled: Bool, outline: UInt32 = 0,
                 ramp: Gradient = Gradient()):
        self.color = color
        self.width = width
        self.filled = filled
        self.outline = outline
        self.ramp = ramp


@fieldwise_init
struct PaintEdit(ImplicitlyCopyable):
    var slot: Int
    var color: UInt32
    var filled: Bool
    var even_odd: Bool
    var info: CurveInfo
    var ramp: Gradient


@fieldwise_init
struct ContourEdit(Movable):
    var slot: Int
    var hidden: Int
    var appended: Int32
    var in_place: Bool
    var back_parts: Int16
    var filled: Bool
    # Expansion creates a row. Conversion to pressure ink borrows an
    # existing one. Discarding a redo branch must only pop created rows.
    var created_row: Bool
    var ink_row: Int
    var ink: List[InkVertex]
    var alternate: BezierPath
    var info: CurveInfo
    var charge: Int
    # For positional warps, a nonempty list addresses the alternate
    # knots in the original path. Other edits own complete contours.
    var indices: List[UInt16]


@fieldwise_init
struct GeometryEdit(Movable):
    """Alternate geometry for a set of existing marks in the same paint order."""
    var slots: List[Int]
    var marks: List[Mark]
    var curves: List[BezierPath]
    var info: List[CurveInfo]
    var gradients: Gradients
    var charge: Int
    # For cuts only. Each entry counts extra pieces, or -1 for a fully erased stroke.
    var tails: List[Int]


@fieldwise_init
struct _CutRun(ImplicitlyCopyable):
    # Move original rows [first, stop) by shift. The count rows immediately
    # below their destination hold the new pieces in drawing order.
    var first: Int
    var stop: Int
    var shift: Int
    var count: Int


struct ApplyLayer[bake_effects: Bool](Movable):
    """Exchange a mask or effect stack and its baked tiles in one undo step."""
    var _layer: Int
    var _revision: UInt64
    var _transfer: PixelTransfer[Self.bake_effects]

    def __init__(out self, book: Studio, layer: Int) raises:
        if (not book.pixel_editable(layer) or (not Self.bake_effects and book.layers[layer].style.alpha_locked)
                or book.active or (book.pixel_target >= 0 and book.pixel_target != layer)):
            comptime if Self.bake_effects:
                raise Error("Choose an unlocked visible pixel layer")
            else:
                raise Error("Unlock the layer and its alpha before applying a mask")
        self._layer = layer
        self._revision = book.revision
        self._transfer = PixelTransfer[Self.bake_effects](book.planes[book.layers[layer].plane],book.pixel_budget-book.pixel_bytes())

    def advance(mut self, book: Studio, tiles: Int) raises -> Bool:
        if book.revision != self._revision:
            raise Error("Layer changed during transfer")
        return self._transfer.advance(book.planes[book.layers[self._layer].plane],tiles)

    def publish(deinit self, mut book: Studio) raises:
        var layer = self._layer
        if (book.revision != self._revision or book.active or book.pixel_target >= 0
                or not book.pixel_editable(layer) or (not Self.bake_effects and book.layers[layer].style.alpha_locked)):
            raise Error("Layer changed during transfer")
        var free = book.pixel_budget-book.pixel_bytes()
        var plane = book.layers[layer].plane
        var transfer = self._transfer^
        var changed = transfer^.publish(book.planes[plane],free)
        comptime if Self.bake_effects:
            book._record_effects(layer,LayerEffects(),BAKE_EFFECTS if changed else EDIT_EFFECTS)
        else:
            book._record_mask(layer,LayerMask(),APPLY_MASK if changed else SET_MASK)


comptime ApplyMask = ApplyLayer[False]
comptime BakeEffects = ApplyLayer[True]


struct Studio(Movable):
    var marks: MarkTable
    var undone: MarkTable
    var curves: List[BezierPath]
    var curve_info: List[CurveInfo]
    var gradients: Gradients
    var curve_knots_used: Int
    var curve_samples_used: Int
    var knot_edits: List[KnotEdit]
    var knot_cursor: Int
    var geometry_edits: List[GeometryEdit]
    var clips: List[ClipEdit]
    var clip_cursor: Int
    var clip_knots: Int
    var transfers: List[LayerTransfer]
    var transfer_cursor: Int
    var stacks: List[StackEdit]
    var stack_cursor: Int
    var stack_cost: Int
    var paint_cursor: Int
    var paints: List[PaintEdit]
    var geometry_cursor: Int
    var geometry_bytes: Int
    var contours: List[ContourEdit]
    var contour_cursor: Int
    var contour_cost: Int
    var patches: List[PatchEdit]
    var patch_cursor: Int
    var splits: List[SegmentEdit]
    var split_cursor: Int
    var order: LayerOrder
    var planes: List[PixelPlane]
    var parked_planes: List[PixelPlane]
    var parked_cursor: Int
    var parked_paint: List[MaskDelta]
    var mask_paint_cursor: Int
    var parked_effects: List[LayerEffects]
    var effect_cursor: Int
    var parked_masks: List[LayerMask]
    var mask_cursor: Int
    var parked_bytes: Int
    var pixel_count: Int
    var pixel_edits: List[PixelEdit]
    var pixel_cursor: Int
    var pixel_target: Int
    var selections: SavedSelections
    var pixel_budget: Int
    var layers: List[Layer]
    var current_layer: Int
    var visibility_bytes: Int
    var layer_edits: List[LayerEdit]
    var layer_cursor: Int
    var profiles: List[WidthEdit]
    var profile_cursor: Int
    var profile_cost: Int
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
        self.marks = MarkTable()
        self.undone = MarkTable()
        self.curves = List[BezierPath]()
        self.curve_info = List[CurveInfo]()
        self.gradients = Gradients()
        self.curve_knots_used = 0
        self.curve_samples_used = 0
        self.knot_edits = List[KnotEdit]()
        self.knot_cursor = 0
        self.geometry_edits = List[GeometryEdit]()
        self.clips = List[ClipEdit]()
        self.clip_cursor = 0
        self.clip_knots = 0
        self.transfers = List[LayerTransfer]()
        self.transfer_cursor = 0
        self.stacks = List[StackEdit]()
        self.stack_cursor = 0
        self.stack_cost = 0
        self.paint_cursor = 0
        self.paints = List[PaintEdit]()
        self.geometry_cursor = 0
        self.geometry_bytes = 0
        self.contours = List[ContourEdit]()
        self.contour_cursor = 0
        self.contour_cost = 0
        self.patches = List[PatchEdit]()
        self.patch_cursor = 0
        self.splits = List[SegmentEdit]()
        self.split_cursor = 0
        self.order = LayerOrder()
        self.planes = List[PixelPlane]()
        self.parked_planes = List[PixelPlane]()
        self.parked_cursor = 0
        self.parked_paint = List[MaskDelta]()
        self.mask_paint_cursor = 0
        self.parked_effects = List[LayerEffects]()
        self.effect_cursor = 0
        self.parked_masks = List[LayerMask]()
        self.mask_cursor = 0
        self.parked_bytes = 0
        self.pixel_count = 0
        self.pixel_edits = List[PixelEdit]()
        self.pixel_cursor = 0
        self.pixel_target = -1
        self.selections = SavedSelections()
        self.pixel_budget = PIXEL_BUDGET
        self.layers = List[Layer]()
        self.layers.append(Layer(LayerStyle(True, False, 100)))
        self.current_layer = 0
        self.visibility_bytes = 0
        self.layer_edits = List[LayerEdit]()
        self.layer_cursor = 0
        self.profiles = List[WidthEdit]()
        self.profile_cursor = 0
        self.profile_cost = 0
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

    def start(mut self, sample: InkSample, uniform: Bool = False, minimum: Float64 = 0.1,
              speed: Float64 = 0, scale: Float64 = 1, steady: Bool = False,
              midpoint: Int = LINEAR_PRESSURE, smooth_pressure: Bool = False) -> Bool:
        if self.active or self.pixel_target >= 0 or not self.editable(self.current_layer) or not sample.valid():
            return False
        self.live.brush = InkBrush(self.diameter, self.diameter if uniform else self.diameter * minimum,
                                   self.tip, self.smooth, 0 if uniform else speed, scale, steady,
                                   LINEAR_PRESSURE if uniform else midpoint, smooth_pressure and not uniform)
        self.live.begin()
        self.active = self.live.append(sample)
        return self.active

    def cancel(mut self):
        # The next mark takes ownership of its point buffer on commit.
        # Never let a dot inherit a cancelled stroke's allocation.
        self.live.cancel(release=True)
        self.active = False

    def take_live_points(mut self) -> List[InkVertex]:
        """End input and transfer the actual points to a mark or staged group."""
        self.live.finish()
        var points = List[InkVertex]()
        swap(points, self.live.points)
        self.active = False
        # Release samples and quads before allocating any replacement.
        self.live = LiveInk()
        # Keep the move-only path for tiny and nearly full lists.
        var spare = points.capacity() - len(points)
        if spare >= 8 and spare * 4 >= points.capacity():
            return copy_vertices(points)
        return points^

    def commit(mut self, filled: Bool = False):
        if not self.active:
            return
        var points = self.take_live_points()
        self.append_mark(Mark(points^, self.color, self.current_layer, filled))

    def visible_count(self) -> Int:
        var n = 0
        for i in range(len(self.layers)):
            ref layer = self.layers[i]
            if layer.style.visible:
                n += len(layer.slots)-layer.erased
        return n

    def has_visible_art(self) -> Bool:
        return self.visible_count() > 0 or self.has_visible_pixels()

    def has_pixels(self) -> Bool:
        return self.pixel_count != 0

    def has_visible_pixels(self) -> Bool:
        if self.has_pixels():
            for i in range(len(self.layers)):
                ref layer = self.layers[i]
                if layer.plane >= 0 and layer.style.visible and self.planes[layer.plane].tile_count():
                    return True
        return False

    def is_pixel(self, layer: Int) -> Bool:
        return 0 <= layer < len(self.layers) and self.layers[layer].plane >= 0

    def pixel_editable(self, layer: Int) -> Bool:
        return (self.is_pixel(layer) and self.layers[layer].style.visible
                and not self.layers[layer].style.locked)

    def pixel_bytes(self) -> Int:
        var total = self.parked_bytes+self.selections.retained_bytes()
        # Undone layer creations still own the redo samples.
        for i in range(len(self.planes)):
            total += self.planes[i].payload_bytes()
        return total

    def save_selection(mut self, slot: Int, channel: ChannelRef, revision: UInt64) raises:
        """Save or clear a slot, independent of which layer is selected."""
        if self.active or self.pixel_target >= 0 or self.revision != revision or not self.has_pixels():
            raise Error("Selection document changed")
        self.selections.check(slot,channel,self.pixel_budget-self.pixel_bytes())
        self._record(EDIT_SELECTION)
        self.selections._record(slot,channel)

    def add_pixel_layer(mut self, width: Int, height: Int) raises:
        self.place_pixels(PixelPlane(width,height,self.pixel_budget))

    def place_pixels(mut self, var plane: PixelPlane) raises:
        """Adopt all source pixels as one undoable layer creation."""
        if self.active or self.pixel_target >= 0 or len(self.layers) >= MAX_LAYERS:
            raise Error("Cannot add a pixel layer")
        if plane.payload_bytes() > self.pixel_budget-self.pixel_bytes():
            raise Error("Not enough memory for this image layer")
        plane.adopt_initial(self.pixel_budget)
        self._record(ADD_PIXELS)
        self.planes.append(plane^)
        self._show_plane()

    def _show_plane(mut self):
        self.current_layer = len(self.layers)
        var layer = Layer(LayerStyle(True,False,100))
        layer.plane = self.pixel_count
        self.layers.append(layer^)
        self.pixel_count += 1

    def duplicate_pixels(mut self, layer: Int) raises:
        """Add an independent top layer. Retain source style and registration."""
        if (self.active or self.pixel_target >= 0 or not self.pixel_editable(layer)
                or len(self.layers) >= MAX_LAYERS):
            raise Error("Cannot duplicate this pixel layer")
        var free = self.pixel_budget-self.pixel_bytes()
        var plane = self.planes[self.layers[layer].plane].duplicate(free)
        self.place_pixel_copy(layer,plane^)

    def place_pixel_copy(mut self, layer: Int, var plane: PixelPlane) raises:
        """Keep a complete or masked copy registered to its source on redo."""
        if (self.active or self.pixel_target >= 0 or not self.pixel_editable(layer)
                or len(self.layers) >= MAX_LAYERS):
            raise Error("Cannot copy this pixel layer")
        ref source = self.planes[self.layers[layer].plane]
        # Selection copies retain raw selected pixels and inherit the
        # source mask separately. A full duplicate already shares it.
        var charge = plane.payload_bytes()-plane.mask.payload_bytes()+source.mask.payload_bytes()
        charge += source.effects.payload_bytes()-plane.effects.payload_bytes()
        if len(plane.effects) and plane.effects != source.effects:
            raise Error("A pixel copy must preserve layer effects")
        if (plane.width != source.width or plane.height != source.height
                or (plane.mask.present() and plane.mask != source.mask)
                or charge > self.pixel_budget-self.pixel_bytes()):
            raise Error("Invalid or oversized pixel copy")
        plane.adopt_initial(self.pixel_budget,shared_base=True)
        if source.mask.present() and not plane.mask.present():
            plane.install_mask(source.mask)
        plane.install_effects(source.effects)
        self._record(DUPLICATE_PIXELS)
        self.planes.append(plane^)
        self.pixel_edits.append(PixelEdit(layer,self.layers[layer].origin))
        self._show_duplicate()

    def _show_duplicate(mut self):
        # Redo visits the source's original state before any subsequent edits.
        var source = self.pixel_edits[self.pixel_cursor].layer
        self.pixel_cursor += 1
        self._show_plane()
        self.layers[self.current_layer].pixel_name = self.layers[source].pixel_name.copy()
        self.layers[self.current_layer].style = self.layers[source].style
        self.layers[self.current_layer].origin = self.layers[source].origin

    def replace_pixels(mut self, layer: Int, var plane: PixelPlane, origin: PixelOrigin) raises:
        """Exchange a whole plane and registration in one chronological edit.
        Earlier strokes stay with the old plane for undo. Redo swaps the
        new plane back, including strokes made after the transform.
        """
        if (self.active or self.pixel_target >= 0 or not self.pixel_editable(layer)
                or not origin.valid() or plane.payload_bytes() > self.pixel_budget-self.pixel_bytes()):
            raise Error("Cannot replace this pixel layer")
        if plane.effects != self.planes[self.layers[layer].plane].effects:
            raise Error("A transform must preserve layer effects")
        var previous = self.planes[self.layers[layer].plane].mask
        if previous.present() != plane.mask.present() or previous.enabled != plane.mask.enabled:
            raise Error("A transform must preserve the layer mask")
        plane.adopt_initial(self.pixel_budget)
        self._record(REPLACE_PIXELS)
        self.pixel_edits.append(PixelEdit(layer,origin))
        self.parked_bytes += plane.payload_bytes()
        self.parked_planes.append(plane^)
        self._restore_pixels(REPLACE_PIXELS,False)
        self.pixel_cursor += 1

    def set_effects(mut self, layer: Int, effects: LayerEffects, revision: UInt64) raises:
        """Exchange the recipe without making a new version of each tile."""
        if (self.active or self.pixel_target >= 0 or not self.pixel_editable(layer)
                or self.revision != revision or effects.payload_bytes() > self.pixel_budget-self.pixel_bytes()):
            raise Error("Cannot change layer effects")
        if self.planes[self.layers[layer].plane].effects == effects:
            raise Error("Layer effects unchanged")
        self._record_effects(layer,effects,EDIT_EFFECTS)

    def _record_effects(mut self, layer: Int, effects: LayerEffects, operation: Int):
        self._record(operation)
        self.pixel_edits.append(PixelEdit(layer,self.layers[layer].origin))
        self.parked_effects.append(effects)
        self.parked_bytes += effects.payload_bytes()
        self._restore_pixels(EDIT_EFFECTS,False)
        self.pixel_cursor += 1

    def set_mask(mut self, layer: Int, mask: LayerMask) raises:
        """Exchange immutable coverage independently of the layer's source RGBA."""
        if self.active or self.pixel_target >= 0 or not self.pixel_editable(layer):
            raise Error("Choose an unlocked visible pixel layer")
        var i = self.layers[layer].plane
        var prior = self.planes[i].mask
        if mask == prior or not mask.fits(self.planes[i].width,self.planes[i].height):
            raise Error("Invalid or unchanged layer mask")
        var operation = SET_MASK
        if mask.channel == prior.channel:
            operation = TOGGLE_MASK
        elif mask == prior.inverted():
            operation = INVERT_MASK
        elif mask.payload_bytes() > self.pixel_budget-self.pixel_bytes():
            raise Error("Not enough memory for this layer mask")
        self._record_mask(layer,mask,operation)

    def paint_mask(mut self, layer: Int, var brush: MaskPaint, revision: UInt64) raises -> Bool:
        if (self.active or self.pixel_target >= 0 or not self.pixel_editable(layer)
                or self.revision != revision):
            raise Error("Mask paint target changed")
        var delta = brush^.finish(self.planes[self.layers[layer].plane].mask)
        if not delta.count():
            return False
        if delta.payload_bytes() > self.pixel_budget-self.pixel_bytes():
            raise Error("Not enough memory to retain this mask stroke")
        self._record(PAINT_MASK)
        self.pixel_edits.append(PixelEdit(layer,self.layers[layer].origin))
        self.parked_bytes += delta.payload_bytes()
        self.parked_paint.append(delta^)
        self._restore_pixels(PAINT_MASK,False)
        self.pixel_cursor += 1
        return True

    def _record_mask(mut self, layer: Int, mask: LayerMask, operation: Int):
        self._record(operation)
        self.pixel_edits.append(PixelEdit(layer,self.layers[layer].origin))
        if operation == SET_MASK or operation == APPLY_MASK:
            self.parked_masks.append(mask)
            self.parked_bytes += mask.payload_bytes()
        # Apply already published the alpha edits. Exchange just the mask.
        self._restore_pixels(SET_MASK if operation == APPLY_MASK else operation,False)
        self.pixel_cursor += 1

    def move_pixels(mut self, layer: Int, origin: PixelOrigin) raises:
        if (self.active or self.pixel_target >= 0 or not self.pixel_editable(layer)
                or not origin.valid() or self.layers[layer].origin == origin):
            raise Error("Invalid pixel layer move")
        self._record(MOVE_PIXELS)
        self.pixel_edits.append(PixelEdit(layer,self.layers[layer].origin))
        self.pixel_cursor += 1
        self.layers[layer].origin = origin
        self.current_layer = layer

    def _restore_pixels(mut self, operation: Int, undoing: Bool):
        self.current_layer = self.pixel_edits[self.pixel_cursor].layer
        if operation == EDIT_EFFECTS or operation == BAKE_EFFECTS:
            self.effect_cursor -= Int(undoing)
            ref plane = self.planes[self.layers[self.current_layer].plane]
            ref other = self.parked_effects[self.effect_cursor]
            self.parked_bytes += plane.effects.payload_bytes()-other.payload_bytes()
            plane._exchange_effects(other)
            self.effect_cursor += Int(not undoing)
            if operation == BAKE_EFFECTS:
                if undoing:
                    _ = plane.undo()
                else:
                    _ = plane.redo()
        elif operation == TOGGLE_MASK or operation == INVERT_MASK:
            ref plane = self.planes[self.layers[self.current_layer].plane]
            var mask = plane.mask
            if operation == INVERT_MASK:
                mask = mask.inverted()
            else:
                mask.enabled = not mask.enabled
            plane._exchange_mask(mask)
        elif operation == PAINT_MASK:
            self.mask_paint_cursor -= Int(undoing)
            ref delta = self.parked_paint[self.mask_paint_cursor]
            var before = delta.payload_bytes()
            self.planes[self.layers[self.current_layer].plane]._exchange_paint(delta)
            self.parked_bytes += delta.payload_bytes()-before
            self.mask_paint_cursor += Int(not undoing)
        elif operation == SET_MASK or operation == APPLY_MASK:
            self.mask_cursor -= Int(undoing)
            ref plane = self.planes[self.layers[self.current_layer].plane]
            ref other = self.parked_masks[self.mask_cursor]
            self.parked_bytes += plane.mask.payload_bytes()-other.payload_bytes()
            plane._exchange_mask(other)
            self.mask_cursor += Int(not undoing)
            if operation == APPLY_MASK:
                if undoing:
                    _ = plane.undo()
                else:
                    _ = plane.redo()
        elif operation == MOVE_PIXELS or operation == REPLACE_PIXELS:
            swap(self.pixel_edits[self.pixel_cursor].alternate,self.layers[self.current_layer].origin)
            if operation == REPLACE_PIXELS:
                self.parked_cursor -= Int(undoing)
                var i = self.layers[self.current_layer].plane
                self.parked_bytes += self.planes[i].payload_bytes()-self.parked_planes[self.parked_cursor].payload_bytes()
                swap(self.planes[i],self.parked_planes[self.parked_cursor])
                self.parked_cursor += Int(not undoing)
        elif undoing:
            _ = self.planes[self.layers[self.current_layer].plane].undo()
        else:
            _ = self.planes[self.layers[self.current_layer].plane].redo()

    def begin_pixels(mut self, layer: Int, selection: PixelMarquee = PixelMarquee.all()) raises:
        if self.active or self.pixel_target >= 0 or not self.pixel_editable(layer):
            raise Error("Choose an unlocked visible pixel layer")
        var free = self.pixel_budget-self.pixel_bytes()
        var plane = self.layers[layer].plane
        var origin = self.layers[layer].origin
        self.planes[plane].begin(max(0,free),self.layers[layer].style.alpha_locked,
                                 selection.local(origin.x,origin.y))
        self.pixel_target = layer

    def cancel_pixels(mut self):
        if self.pixel_target >= 0:
            self.planes[self.layers[self.pixel_target].plane].cancel()
            self.pixel_target = -1

    def commit_pixels(mut self) raises -> Bool:
        if self.pixel_target < 0:
            return False
        var layer = self.pixel_target
        self.pixel_target = -1
        if not self.planes[self.layers[layer].plane].commit():
            return False
        self._record_pixels(layer)
        return True

    def apply_patch(mut self, layer: Int, var patch: PixelPatch, revision: UInt64) raises:
        if self.active or self.pixel_target >= 0 or self.revision != revision or not self.pixel_editable(layer):
            raise Error("Pixel patch target changed")
        var free = self.pixel_budget-self.pixel_bytes()
        patch^.publish(self.planes[self.layers[layer].plane],free,self.layers[layer].style.alpha_locked)
        self._record_pixels(layer)

    def _record_pixels(mut self, layer: Int):
        self._record(EDIT_PIXELS)
        self.pixel_edits.append(PixelEdit(layer,self.layers[layer].origin))
        self.pixel_cursor += 1
        self.current_layer = layer

    def _discard_pixel_redo(mut self):
        self.selections.discard_redo()
        while len(self.parked_paint) > self.mask_paint_cursor:
            self.parked_bytes -= self.parked_paint.pop().payload_bytes()
        while len(self.parked_effects) > self.effect_cursor:
            self.parked_bytes -= self.parked_effects.pop().payload_bytes()
        while len(self.parked_masks) > self.mask_cursor:
            self.parked_bytes -= self.parked_masks.pop().payload_bytes()
        while len(self.parked_planes) > self.parked_cursor:
            var removed = self.parked_planes.pop()
            self.parked_bytes -= removed.payload_bytes()
        while len(self.planes) > self.pixel_count:
            _ = self.planes.pop()
        while len(self.pixel_edits) > self.pixel_cursor:
            _ = self.pixel_edits.pop()
        for i in range(self.pixel_count):
            self.planes[i].discard_redo()

    def require_vectors(self) raises:
        if self.has_pixels():
            raise Error("This format cannot preserve pixel layers")

    def editable(self, layer: Int) -> Bool:
        return (0 <= layer < len(self.layers) and self.layers[layer].plane < 0
                and self.layers[layer].style.visible
                and not self.layers[layer].style.locked)

    def can_touch(self, slot: Int) -> Bool:
        return (0 <= slot < len(self.marks) and not self.marks[slot].hidden
                and self.marks[slot].layer == self.current_layer and self.editable(self.current_layer))

    def change_layer(mut self, index: Int, style: LayerStyle) -> Bool:
        if (self.active or self.pixel_target >= 0 or index < 0 or index >= MAX_LAYERS or index > len(self.layers)
                or not style.mode.valid() or style.opacity < 1 or style.opacity > 100):
            return False
        var added = index == len(self.layers)
        if style.alpha_locked and (added or not self.is_pixel(index)):
            return False
        var before = style if added else self.layers[index].style
        if not added and before == style:
            return False
        self._record(EDIT_LAYER)
        self.layer_edits.append(LayerEdit(index, added, before, style,-1,-1))
        self.layer_cursor += 1
        if added:
            self.layers.append(Layer(style))
        else:
            self.layers[index].style = style
        self.current_layer = index
        return True

    def move_layer(mut self, index: Int, target: Int) -> Bool:
        if self.active or not 0 <= index < len(self.layers) or not 0 <= target < len(self.layers):
            return False
        var source = self.order.position(index)
        if source == target:
            return False
        var style = self.layers[index].style
        self._record(EDIT_LAYER)
        self.layer_edits.append(LayerEdit(index,False,style,style,source,target))
        self.layer_cursor += 1
        self.order._move(source,target)
        self.current_layer = index
        return True

    def can_redo(self) -> Bool:
        return self.cursor < len(self.history)

    def _record(mut self, operation: Int):
        self.cancel_pixels()
        if self.can_redo() and len(self.planes):
            self._discard_pixel_redo()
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
        while len(self.profiles) > self.profile_cursor:
            _ = self.profiles.pop()
        while len(self.colors) > self.color_cursor:
            _ = self.colors.pop()
        while len(self.clips) > self.clip_cursor:
            _ = self.clips.pop()
        while len(self.transfers) > self.transfer_cursor:
            _ = self.transfers.pop()
        while len(self.stacks) > self.stack_cursor:
            _ = self.stacks.pop()
        while len(self.paints) > self.paint_cursor:
            _ = self.paints.pop()
        while len(self.geometry_edits) > self.geometry_cursor:
            _ = self.geometry_edits.pop()
        while len(self.contours) > self.contour_cursor:
            if self.contours[len(self.contours)-1].created_row:
                # All rows allocated by undone commands form one suffix,
                # interleaved with rows allocated by ordinary appends.
                self.gradients.put(len(self.curves)-1,Gradient())
                _ = self.curves.pop()
                _ = self.curve_info.pop()
            _ = self.contours.pop()
        while len(self.patches) > self.patch_cursor:
            _ = self.patches.pop()
        while len(self.splits) > self.split_cursor:
            _ = self.splits.pop()
        while len(self.knot_edits) > self.knot_cursor:
            _ = self.knot_edits.pop()
        # Undone appends are ordered newest first, just like the path table tail.
        for i in range(len(self.undone)):
            if self.undone[i].curve >= 0:
                self.gradients.put(len(self.curves)-1,Gradient())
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

    def can_draw_inside(self, slot: Int) -> Bool:
        if self.active or not 0 <= slot < len(self.marks) or len(self.layers) >= MAX_LAYERS:
            return False
        ref mark = self.marks[slot]
        if (mark.hidden or mark.curve < 0 or not self.editable(mark.layer)
                or self.layers[mark.layer].boundary.count()):
            return False
        ref path = self.curves[Int(mark.curve)]
        return (path.closed and path.count() <= MAX_CLIP_KNOTS
                and self.clip_knots+path.count() <= CLIP_HISTORY_KNOTS)

    def inside_boundary(self, slot: Int) raises -> BezierPath:
        """An independent snapshot shared by the preview and publication."""
        if not self.can_draw_inside(slot):
            raise Error("Need one closed path on an editable, unclipped layer")
        var delta = self.offset(slot)
        ref path = self.curves[Int(self.marks[slot].curve)]
        var boundary = BezierPath(MAX_CLIP_KNOTS)
        for knot in path._knots:
            boundary._knots.append(shifted(knot,delta.x,delta.y))
        boundary.closed = True
        boundary.even_odd = path.even_odd
        validate_clip(boundary)
        return boundary^

    def draw_inside(mut self, slot: Int, var content: Studio = Studio()) raises:
        # Validate before recording. The layer and all initial marks are one edit.
        var boundary = self.inside_boundary(slot)
        var source = self.marks[slot].layer
        if len(content.marks):
            self._check_group(content,source)
        self._insert_vector_layer(source,boundary^,content^)

    def place_trace(mut self, source: Int, var path: BezierPath, color: UInt32) raises:
        """Place a filled outline immediately above the source without changing pixels."""
        if (self.active or self.pixel_target >= 0 or not self.pixel_editable(source)
                or len(self.layers) >= MAX_LAYERS or not (color & 255)
                or not path.closed or not path.even_odd):
            raise Error("Need an editable pixel layer, visible fill and room for a new layer")
        var content = Studio()
        content.append_curve(path^,color,1,0,False,True)
        self._check_content(content)
        self._insert_vector_layer(source,BezierPath(),content^)

    def _insert_vector_layer(mut self, source: Int, var boundary: BezierPath, var content: Self):
        # The existing Draw Inside history owns a new layer and its initial
        # marks together. An empty boundary creates an ordinary vector layer.
        var pos = self.order.position(source)+1
        var n = len(content.marks)
        self._record(EDIT_CLIP)
        self.clips.append(ClipEdit(len(self.layers),source,pos,True,boundary^,n))
        self._apply_clip(False)
        if n:
            self._install_group(content^,self.current_layer)

    def release_clip(mut self, layer: Int) raises:
        if self.active or not self.editable(layer) or not self.layers[layer].boundary.count():
            raise Error("Need an editable clipped layer")
        self._record(EDIT_CLIP)
        self.clips.append(ClipEdit(layer,layer,-1,False,BezierPath(),0))
        self._apply_clip(False)

    def _apply_clip(mut self, undoing: Bool):
        if undoing:
            self.clip_cursor -= 1
        ref edit = self.clips[self.clip_cursor]
        if edit.created and not undoing:
            self.layers.append(Layer(LayerStyle(True,False,100)))
            self.order._move(edit.layer,edit.position)
            self.clip_knots += edit.alternate.count()
        swap(edit.alternate,self.layers[edit.layer].boundary)
        self.current_layer = edit.layer
        if edit.created and undoing:
            self.clip_knots -= edit.alternate.count()
            self.order._move(edit.position,edit.layer)
            self.visibility_bytes -= self.layers[edit.layer].visibility.retained_bytes()
            _ = self.layers.pop()
            self.current_layer = edit.source
        if not undoing:
            self.clip_cursor += 1

    def transfer(mut self, mut slots: List[Int], target: Int) raises:
        """Collect into a new top layer or send to an existing layer.

        Preserve the sorted global slot lists and ordering of unseen neighbors.
        Each moved mark leaves a hidden, empty slot until history is compacted.
        The existing drawing limit bounds both these slots and the transfer log.
        """
        var created = target == len(self.layers)
        if (self.active or not 1 <= len(slots) <= STACK_LIMIT
                or len(self.marks)+len(slots) > MAX_DRAWING_MARKS
                or not 0 <= target < MAX_LAYERS or (not created and not self.editable(target))):
            raise Error("Invalid destination or selection size")
        var source = -1
        var previous = -1
        for slot in slots:
            if slot <= previous or slot >= len(self.marks) or self.marks[slot].hidden:
                raise Error("Invalid transfer selection")
            if source < 0:
                source = self.marks[slot].layer
                if source == target or not self.editable(source):
                    raise Error("Invalid source layer")
            if self.marks[slot].layer != source:
                raise Error("Mixed source layers")
            previous = slot
        self._record(TRANSFER_MARKS)
        for slot in slots:
            self.slots.append(slot)
        self.transfers.append(LayerTransfer(source,target,created,len(slots)))
        var start = len(self.marks)
        self._send_to_layer()
        for i in range(len(slots)):
            slots[i] = start+i

    def _send_to_layer(mut self):
        var index = self.transfer_cursor
        var source = self.transfers[index].source
        var target = self.transfers[index].target
        if self.transfers[index].created:
            self.layers.append(Layer(LayerStyle(True,False,100)))
        var n = self.transfers[index].count
        for i in range(n):
            var slot = self.slots[self.hidden_count+i]
            var pos = paint_position(self.layers[source].slots,slot)
            var box = InkBounds.uncullable()
            if pos < self.layers[source].visibility.count():
                box = self.layers[source].visibility.cached_bounds(pos)
                _ = self.layers[source].visibility.update(pos,InkBounds.empty())
            var mark = Mark(List[InkVertex](),0,source)
            mark.hidden = True
            swap(mark,self.marks[slot])
            mark.layer = target
            self._index_box(target,box,0)
            self.marks.append(mark^)
        self.hidden_count += n
        self.layers[source].erased += n
        self.current_layer = target
        self.transfer_cursor += 1

    def _return_to_layer(mut self):
        self.transfer_cursor -= 1
        ref edit = self.transfers[self.transfer_cursor]
        ref target = self.layers[edit.target]
        var n = edit.count
        self.hidden_count -= n
        for i in range(n-1,-1,-1):
            var slot = self.slots[self.hidden_count+i]
            var mark = self.marks.pop()
            mark.layer = edit.source
            self.marks[slot] = mark^
            _ = target.slots.pop()
            ref source = self.layers[edit.source]
            var pos = paint_position(source.slots,slot)
            if pos < source.visibility.count():
                var box = InkBounds.uncullable()
                if len(target.slots) < target.visibility.count():
                    box = target.visibility.cached_bounds(len(target.slots))
                _ = source.visibility.update(pos,box)
        target.visibility.truncate(len(target.slots))
        self.layers[edit.source].erased -= n
        if edit.created:
            self.visibility_bytes -= target.visibility.retained_bytes()
            _ = self.layers.pop()
        self.current_layer = edit.source

    def _stack_neighbors(self, slots: List[Int], depth: Depth, mut ranks: List[Int]) raises -> List[Int]:
        # In each gap only the first visible neighbor in the direction of
        # travel can move. Keep that neighbor and every selected position in
        # paint order. Adjacent selected positions still form a single run.
        ref positions = self.layers[self.current_layer].slots
        var visible = List[Int](capacity=min(2*len(slots),STACK_LIMIT))
        var work = len(slots)
        var step = 1 if depth == Depth.RAISE else -1
        for i in range(len(slots)):
            var pos = paint_position(positions,slots[i])
            if pos < 0:
                raise Error("Incomplete paint range")
            if step > 0:
                ranks.append(len(visible))
                visible.append(pos)
            var next_index = i+step
            var stop_slot = slots[next_index] if 0 <= next_index < len(slots) else -1
            var j = pos+step
            while 0 <= j < len(positions) and positions[j] != stop_slot:
                # Hidden rows consume the scan budget but stay in place.
                work += 1
                if work > STACK_LIMIT:
                    raise Error("Stack range too large")
                if not self.marks[positions[j]].hidden:
                    visible.append(j)
                    break
                j += step
            if step < 0:
                ranks.append(len(visible))
                visible.append(pos)
        return visible^

    def restack(mut self, mut slots: List[Int], depth: Depth) raises -> Bool:
        """Leave global slots sorted. Hidden marks keep their original ordinals."""
        if (self.active or not 1 <= len(slots) <= STACK_LIMIT or not 0 <= depth.value <= 3
                or not self.editable(self.current_layer)):
            raise Error("Invalid stack request")
        var previous = -1
        for slot in slots:
            if slot <= previous or not self.can_touch(slot):
                raise Error("Invalid stack selection")
            previous = slot
        ref positions = self.layers[self.current_layer].slots
        var ranks = List[Int](capacity=len(slots))
        var visible: List[Int]
        if depth == Depth.LOWER or depth == Depth.RAISE:
            visible = self._stack_neighbors(slots,depth,ranks)
        else:
            var first = 0 if depth == Depth.BACK else paint_position(positions,slots[0])
            var stop = len(positions) if depth == Depth.FRONT else paint_position(positions,previous)+1
            if stop-first > STACK_LIMIT:
                raise Error("Stack range too large")
            visible = List[Int](capacity=stop-first)
            for i in range(first,stop):
                var slot = positions[i]
                if self.marks[slot].hidden:
                    continue
                if len(ranks) < len(slots) and slots[len(ranks)] == slot:
                    ranks.append(len(visible))
                visible.append(i)
        if len(ranks) != len(slots):
            raise Error("Incomplete paint range")
        var edit = plan_stack(self.current_layer,visible,ranks,depth)
        if not len(edit.cycles):
            return False
        if self.stack_cost + edit.cost() > STACK_HISTORY_WORDS:
            raise Error("Stack history full")
        for i in range(len(slots)):
            slots[i] = positions[visible[ranks[i]]]
        self._record(EDIT_STACK)
        self.stack_cost += edit.cost()
        self.stacks.append(edit^)
        self._rotate_stack(self.stack_cursor,False)
        self.stack_cursor += 1
        return True

    def _rotate_tail(mut self, first: Int, count: Int, undoing: Bool):
        """Move the last count marks to first, or undo that shift, in-place."""
        ref layer = self.layers[self.marks[len(self.marks)-1].layer]
        var size = len(layer.slots)-first
        if size <= count:
            return
        # The gcd of count and size is the number of disjoint cycles.
        var cycles = size
        var step = count
        while step:
            var rest = cycles%step
            cycles = step
            step = rest
        var shift = size-count if undoing else count
        var carry = Mark(List[InkVertex](),0)
        var box = InkBounds.uncullable()
        for start in range(cycles):
            swap(carry,self.marks[layer.slots[first+start]])
            layer.visibility.exchange_box(first+start,box)
            var pos = start
            while True:
                pos += shift
                if pos >= size:
                    pos -= size
                swap(carry,self.marks[layer.slots[first+pos]])
                layer.visibility.exchange_box(first+pos,box)
                if pos == start:
                    break
        layer.visibility.finish_rotation(first,len(layer.slots))

    def _rotate_stack(mut self, index: Int, reverse: Bool):
        # A mark owns its vertex buffer and references its curve and placement.
        # Move all three together. Never rescan a pressure stroke for its box.
        ref edit = self.stacks[index]
        ref layer = self.layers[edit.layer]
        var carry = Mark(List[InkVertex](),0)
        var box = InkBounds.uncullable()
        var start = 0
        while start < len(edit.cycles):
            var end = start
            while edit.cycles[end] >= 0:
                end += 1
            for i in range(start,end+2):
                var j = start if i > end else i
                if reverse:
                    j = end-(j-start)
                var packed = Int(edit.cycles[j])
                var pos = -1-packed if packed < 0 else packed
                swap(carry,self.marks[layer.slots[pos]])
                layer.visibility.exchange_box(pos,box)
            start = end+1
        layer.visibility.finish_exchange(edit.cycles)

    def place_axis(mut self, targets: List[AxisPlacement], vertical: Bool) -> Bool:
        """Apply distinct absolute offsets in paint order as one move."""
        if (self.active or not len(targets) or len(targets) > MAX_DRAWING_MARKS
                or len(self.placements)+len(targets) > 2147483647):
            return False
        var previous = -1
        for target in targets:
            if (target.slot <= previous or not self.can_touch(target.slot)
                    or not (abs(target.value) <= 1e10)):
                return False
            var old = self.offset(target.slot)
            if target.value == (old.y if vertical else old.x):
                return False
            previous = target.slot
        self._record(MOVE_MARKS)
        var first = len(self.placements)
        for target in targets:
            var slot = target.slot
            var pos = self.offset(slot)
            if vertical:
                pos.y = target.value
            else:
                pos.x = target.value
            self.placements.append(Placement(Int32(slot), self.marks[slot].placement, pos))
            self.marks[slot].placement = Int32(len(self.placements)-1)
            self.refresh_bounds(slot)
        self.moves.append(MoveEdit(first,len(self.placements)))
        self.move_cursor += 1
        return True

    def scan_palette(self, slots: List[Int], mut palette: Palette) raises:
        if (self.active or palette.revision != self.revision or palette.layer != self.current_layer
                or palette.total != len(slots)):
            raise Error("Palette selection expired")
        if palette.ready():
            return
        var remaining = PALETTE_SLICE
        while palette.next < palette.total and remaining > 0:
            var slot = slots[palette.next]
            if not self.can_touch(slot):
                raise Error("Invalid palette source")
            palette.add(slot,self.marks[slot].color)
            remaining -= 1
            var curve = Int(self.marks[slot].curve)
            if curve >= 0 and not palette.overflow:
                var outline = self.curve_info[curve].outline
                if outline or curve in self.gradients.rows:
                    palette.add_extras(outline,self.gradients.get(curve))
                    remaining -= swatch.MAX_PARTS-1
        if palette.ready():
            palette.finish_paints()

    @always_inline
    def _palette_row(self, palette: Palette, slot: Int, previous: Int) -> Int:
        # remap already checked the current layer once for the whole selection.
        if (slot <= previous or slot >= len(palette.ids) or slot >= len(self.marks)
                or self.marks[slot].hidden or self.marks[slot].layer != self.current_layer):
            return -1
        var i = Int(palette.ids[slot])-1
        if not 0 <= i < len(palette.rows) or palette.rows[i].source != (self.marks[slot].color & RGB_MASK):
            return -1
        return i

    def remap(mut self, slots: List[Int], palette: Palette) -> Bool:
        """Resolve every replacement against original colors before publishing."""
        var n = len(palette.rows)
        if (self.active or self.revision != palette.revision or self.current_layer != palette.layer
                or not self.editable(self.current_layer) or not palette.ready()
                or len(slots) != palette.total or len(slots) > MAX_DRAWING_MARKS
                or not 1 <= n <= MAX_SWATCHES):
            return False
        var limit = len(slots)*(swatch.MAX_PARTS if palette.extended() else 1)
        var changed = 0
        for row in palette.rows:
            if (row.source | row.target) & 255 or not 1 <= row.count <= limit:
                return False
            if row.source != row.target:
                changed += row.count
        comptime assert MAX_DRAWING_MARKS <= 1 << swatch.SLOT_BITS
        if not 1 <= changed <= limit:
            return False
        var available = COLOR_BUDGET_WORDS-self.color_cost-16
        var size = 2*n+changed
        var dense = False
        var bits = swatch.row_width(n)
        if palette.extended():
            size = min(available,2*n+min(changed,2*len(slots)))
        elif 0 <= slots[0] < MAX_DRAWING_MARKS and slots[len(slots)-1] == slots[0]+len(slots)-1:
            # Candidate only. Strict ordering and source assignments are checked below.
            var group = 32//bits
            var packed = 1+(len(slots)+group-1)//group
            if packed < changed and (DENSE_VISIT_LIMIT*changed >= len(slots) or size > available):
                dense = True
                size = 2*n+packed
        if size <= 2*n or size > available:
            return False
        var counts = List[Int](length=n,fill=0)
        var words = List[UInt32](capacity=size)
        for row in palette.rows:
            words.append(row.source)
            words.append(row.target)
        var previous = -1
        if dense:
            words.append(UInt32(slots[0]))
            var packed = UInt32(0)
            var shift = 0
            for slot in slots:
                var index = self._palette_row(palette,slot,previous)
                if index < 0:
                    return False
                previous = slot
                counts[index] += 1
                packed |= UInt32(index) << UInt32(shift)
                shift += bits
                if shift+bits > 32:
                    words.append(packed)
                    shift = 0
                    packed = 0
            if shift:
                words.append(packed)
            if len(words) != size or not palette.counts_match(counts):
                return False
            return self._publish_color(ColorEdit(words^,COLOR_DENSE,UInt32(2*n),UInt32(len(slots))))
        if not palette.extended():
            for slot in slots:
                var i = self._palette_row(palette,slot,previous)
                if i < 0:
                    return False
                previous = slot
                counts[i] += 1
                if palette.rows[i].source != palette.rows[i].target:
                    if len(words) == size:
                        return False
                    words.append((UInt32(slot) << swatch.SLOT_SHIFT) | UInt32(i))
            if len(words) != size or not palette.counts_match(counts):
                return False
            return self._publish_color(ColorEdit(words^,COLOR_PALETTE,UInt32(2*n),0))
        # All paints retains the main-only scan in alternate. Its IDs are
        # unique by slot. Checking the full strictly increasing selection and
        # its RGBs below accounts for each main paint exactly once.
        if len(palette.alternate) > n:
            return False
        for i in range(len(palette.alternate)):
            var main = palette.alternate[i]
            if main.source != palette.rows[i].source or not 1 <= main.count <= len(slots):
                return False
            counts[i] = main.count
        for slot in slots:
            var i = self._palette_row(palette,slot,previous)
            if i < 0:
                return False
            previous = slot
            var edit = palette.rows[i].source != palette.rows[i].target
            var curve = Int(self.marks[slot].curve)
            if curve < 0:
                if edit:
                    if len(words) >= size:
                        return False
                    words.append((UInt32(slot) << swatch.SLOT_SHIFT) | UInt32(i))
                continue
            var parts = swatch.PaintChanges()
            if edit:
                parts.take(swatch.MAIN,i)
            var outline = self.curve_info[curve].outline
            if outline and not palette.collect(parts,counts,swatch.BORDER,outline):
                return False
            var ramp = self.gradients.get(curve)
            if ramp.end:
                if not palette.collect(parts,counts,swatch.END,ramp.end):
                    return False
                for j in range(ramp.stops.count()):
                    if not palette.collect(parts,counts,swatch.INTERIOR+j,ramp.stops.colors[j]):
                        return False
            if not parts.append_to(words,size,slot):
                return False
        if not palette.counts_match(counts):
            return False
        if len(words) < size:
            # The upper bound includes marks with no changes. Release spare
            # capacity before retaining the record for the life of the undo.
            var tight = List[UInt32](capacity=len(words))
            tight.extend(words^)
            words = tight^
        return self._publish_color(ColorEdit(words^,COLOR_PAINTS,UInt32(2*n),0))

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
        return self._publish_color(ColorEdit(words^,stride,before,after))

    def _publish_color(mut self, var change: ColorEdit) -> Bool:
        self._record(RECOLOR_MARKS)
        self.color_cost += change.cost()
        self.color_cursor += 1
        change.apply(self.marks,self.curve_info,self.gradients,False)
        self.colors.append(change^)
        return True

    def _check_group(self, stage: Self, layer: Int) raises:
        if not self.editable(layer):
            raise Error("Drawing cannot accept this group")
        self._check_content(stage)

    def _check_content(self, stage: Self) raises:
        var n = len(stage.marks)
        if (not n or self.active or stage.has_pixels()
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

    def append_group(mut self, var stage: Self, layer: Int, behind: Bool = False, first: Int = 0, replace_guide: Bool = False) raises:
        """Publish an isolated, validated batch of author geometry as one edit."""
        self._check_group(stage,layer)
        var n = len(stage.marks)
        var end = len(self.layers[layer].slots)
        if not 0 <= first <= end or (first and not behind):
            raise Error("Invalid insertion point")
        if replace_guide:
            if not first or n > BRUSH_MARKS or end-first > STACK_LIMIT:
                raise Error("Cannot replace this guide")
            ref guide = self.marks[self.layers[layer].slots[first-1]]
            if guide.hidden or (guide.curve >= 0 and self.curves[Int(guide.curve)].compound()):
                raise Error("Expected a visible single contour")
        elif behind and (n > MAX_UNDERPAINT or end-first > STACK_LIMIT):
            raise Error("Move fewer objects for Draw Behind")
        var operation = (BEHIND_GROUP if behind else APPEND_GROUP)-n
        if replace_guide:
            operation = BRUSH_GROUP-(first-1)*BRUSH_MARKS-n
        elif first:
            operation = INSERT_GROUP-(first-1)*MAX_UNDERPAINT-n
        self._record(operation)
        if replace_guide:
            var slot = self.layers[layer].slots[first-1]
            self.slots.append(slot)
            self._set_join_hidden(slot,True)
        self.current_layer = layer
        self._install_group(stage^,layer)
        if behind:
            self._rotate_tail(first,n,False)

    def _install_group(mut self, var stage: Self, layer: Int):
        var n = len(stage.marks)
        self.curve_samples_used += stage.curve_samples_used
        self.curve_knots_used += stage.curve_knots_used
        var info_in = List[CurveInfo]()
        swap(info_in, stage.curve_info)
        self.curve_info.extend(info_in^)
        for i in range(n):
            ref mark = stage.marks[i]
            mark.layer = layer
            if mark.curve >= 0:
                if len(stage.gradients.rows):
                    var row = Int(mark.curve)
                    self.gradients.put(row+len(self.curves),stage.gradients.get(row))
                mark.curve += Int32(len(self.curves))
            self._index_append(mark, i)
        var curves_in = List[BezierPath]()
        swap(curves_in, stage.curves)
        self.curves.extend(curves_in^)
        self.marks.transfer(stage.marks)

    def append_mark(mut self, var mark: Mark):
        if self.is_pixel(mark.layer):
            return
        self._record(APPEND_MARK)
        self._index_append(mark)
        self.marks.append(mark^)

    def append_curve(mut self, var path: BezierPath, color: UInt32, width: Float64,
                     layer: Int, record: Bool = True, filled: Bool = False, outline: UInt32 = 0,
                     ramp: Gradient = Gradient()) raises:
        if self.is_pixel(layer):
            raise Error("Choose a vector layer")
        if ramp != Gradient() and (not filled or not path.closed or not ramp.valid()):
            raise Error("Invalid gradient fill")
        if (not 0 <= layer < len(self.layers) or len(self.marks) >= MAX_DRAWING_MARKS
                or self.curve_knots_used + path.count() > MAX_DOCUMENT_KNOTS):
            raise Error("Pen drawing capacity exceeded")
        var info = measure_curve(path, width, filled, outline)
        if record:
            self._record(APPEND_MARK)
        self.curve_knots_used += path.count()
        self.curve_samples_used += info.sample_count()
        var mark = Mark(List[InkVertex](), color, layer, filled)
        mark.curve = Int32(len(self.curves))
        if ramp.end:
            self.gradients.put(len(self.curves),ramp)
        self.curve_info.append(info)
        self.curves.append(path^)
        self._index_append(mark)
        self.marks.append(mark^)

    def path_paint(self, slot: Int) -> PathPaint:
        ref mark = self.marks[slot]
        var info = self.curve_info[Int(mark.curve)]
        return PathPaint(mark.color,info.width,mark.filled,info.outline,self.gradients.get(Int(mark.curve)))

    def _exchange_paint(mut self, index: Int):
        var slot = self.paints[index].slot
        ref mark = self.marks[slot]
        var row = Int(mark.curve)
        if self.curves[row].even_odd != self.paints[index].even_odd:
            swap(self.curves[row].even_odd,self.paints[index].even_odd)
            self.curves[row].revision += 1
        swap(mark.color,self.paints[index].color)
        swap(mark.filled,self.paints[index].filled)
        self.curve_samples_used += self.paints[index].info.sample_count()-self.curve_info[row].sample_count()
        var ramp = self.gradients.get(row)
        self.gradients.put(row,self.paints[index].ramp)
        self.paints[index].ramp = ramp
        swap(self.curve_info[row],self.paints[index].info)
        self.refresh_bounds(slot)

    def toggle_fill_rule(mut self, slot: Int) raises:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0
                or not self.marks[slot].filled or self.paint_cursor >= MAX_PAINT_EDITS):
            raise Error("Choose an editable path fill")
        var row = Int(self.marks[slot].curve)
        var edit = PaintEdit(slot,self.marks[slot].color,True,not self.curves[row].even_odd,
                             self.curve_info[row],self.gradients.get(row))
        self._record(EDIT_PAINT)
        self.paints.append(edit)
        self._exchange_paint(self.paint_cursor)
        self.paint_cursor += 1

    def set_path_paint(mut self, slot: Int, value: PathPaint) raises:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0
                or self.paint_cursor >= MAX_PAINT_EDITS or value == self.path_paint(slot)):
            raise Error("Path paint unavailable")
        var row = Int(self.marks[slot].curve)
        if value.filled and not self.curves[row].closed:
            raise Error("Close this path before filling")
        if value.ramp != Gradient() and (not value.filled or not value.ramp.valid()):
            raise Error("Invalid linear paint")
        var info = measure_curve(self.curves[row],value.width,value.filled,value.outline)
        self._record(EDIT_PAINT)
        self.paints.append(PaintEdit(slot,value.color,value.filled,self.curves[row].even_odd,info,value.ramp))
        self._exchange_paint(self.paint_cursor)
        self.paint_cursor += 1

    def _exchange_geometry(mut self, index: Int):
        # The exchange is synchronous. Coalesce consecutive replacements
        # in one paint block, including descending slots from a cut.
        var pending_layer = -1
        var pending_block = -1
        for i in range(len(self.geometry_edits[index].slots)):
            var slot = self.geometry_edits[index].slots[i]
            ref edit = self.geometry_edits[index]
            if len(edit.tails) and edit.tails[i] < 0:
                self._set_join_hidden(slot,not self.marks[slot].hidden)
                continue
            ref mark = self.marks[slot]
            swap(mark.placement,edit.marks[i].placement)
            var row = Int(mark.curve)
            if row < 0:
                swap(mark.points,edit.marks[i].points)
            else:
                var j = Int(edit.marks[i].curve)
                self.curve_samples_used += edit.info[j].sample_count()-self.curve_info[row].sample_count()
                edit.curves[j].revision = self.curves[row].revision+1
                swap(self.curves[row],edit.curves[j])
                if len(edit.gradients.rows):
                    var old = self.gradients.get(row)
                    if old.end:
                        self.gradients.put(row,edit.gradients.get(j))
                        edit.gradients.put(j,old)
                swap(self.curve_info[row],edit.info[j])
            var layer = mark.layer
            var pos = paint_position(self.layers[layer].slots,slot)
            if 0 <= pos < self.layers[layer].visibility.count():
                var block = pos//VISIBILITY_BLOCK
                if layer != pending_layer or block != pending_block:
                    if pending_layer >= 0:
                        self.layers[pending_layer].visibility.finish_block(pending_block)
                    pending_layer = layer
                    pending_block = block
                var box = self.bounds(slot)
                self.layers[layer].visibility.insert_box(pos,box)
        if pending_layer >= 0:
            self.layers[pending_layer].visibility.finish_block(pending_block)

    def cut_ink(mut self, gaps: List[Gap]) raises:
        """Prepare all survivors and check the expanded paint span before publication."""
        if self.active or not 1 <= len(gaps) <= MAX_CUTS:
            raise Error("Invalid cut")
        var edit = GeometryEdit(List[Int](),List[Mark](),List[BezierPath](),List[CurveInfo](),
                                Gradients(),512,List[Int]())
        var extras = List[Mark]()
        var previous = len(self.marks)
        var layer = -1
        var start = 0
        var work = 0
        var samples = 0
        while start < len(gaps):
            var slot = gaps[start].slot
            if not 0 <= slot < previous:
                raise Error("Invalid cut order")
            previous = slot
            ref source = self.marks[slot]
            if layer < 0:
                layer = source.layer
            samples += len(source.points)
            if (layer != source.layer or not self.editable(layer) or source.filled or source.hidden
                    or source.curve >= 0 or not len(source.points) or samples > CUT_SAMPLES):
                raise Error("Invalid pressure stroke or too many samples")
            var stop = start+1
            while stop < len(gaps) and gaps[stop].slot == slot:
                stop += 1
            var pieces = surviving_sections(source.points,gaps,start,stop)
            var tails = len(pieces)-1
            edit.slots.append(slot)
            edit.tails.append(tails)
            var first = Mark(List[InkVertex](),source.color,layer)
            first.placement = source.placement
            if tails >= 0:
                swap(first.points,pieces[0])
                edit.charge += 24*max(source.points.capacity(),first.points.capacity())
            edit.marks.append(first^)
            edit.charge += 256
            if tails > 0:
                ref slots = self.layers[layer].slots
                # Descending sources only extend the affected span.
                work = len(slots)-paint_position(slots,slot)-1+len(extras)+tails
                for j in range(1,len(pieces)):
                    var part = Mark(List[InkVertex](),source.color,layer)
                    part.placement = source.placement
                    swap(part.points,pieces[j])
                    edit.charge += 128+24*part.points.capacity()
                    extras.append(part^)
            start = stop
        if (work > STACK_LIMIT or len(self.marks)+len(extras) > MAX_DRAWING_MARKS
                or self.geometry_bytes+edit.charge > GEOMETRY_HISTORY_BYTES):
            raise Error("Cut exceeds stack or history limit")
        self._record(CUT_INK)
        for i in range(len(edit.slots)):
            if edit.tails[i] < 0:
                self.slots.append(edit.slots[i])
        self.geometry_bytes += edit.charge
        self.geometry_edits.append(edit^)
        self._exchange_geometry(self.geometry_cursor)
        self.geometry_cursor += 1
        # Reuse the exact same tail insertion path for first publication and redo.
        while len(extras):
            self.undone.append(extras.pop())
        self._cut_tails(self.geometry_cursor-1,False)

    def _slide_cut(mut self, layer: Int, source: Int, target: Int):
        # The destination is always an empty header. The source becomes the
        # next gap. Keep other layers in their original global slots.
        var a = self.layers[layer].slots[source]
        var b = self.layers[layer].slots[target]
        var carry = Mark(List[InkVertex](),0,layer)
        swap(carry,self.marks[a])
        swap(carry,self.marks[b])
        self.layers[layer].visibility.move_box(source,target)

    def _cut_tails(mut self, index: Int, undoing: Bool):
        var total = 0
        for count in self.geometry_edits[index].tails:
            total += max(0,count)
        if not total:
            return
        var layer = self.marks[self.geometry_edits[index].slots[0]].layer
        var stop = len(self.layers[layer].slots)-(total if undoing else 0)
        var runs = List[_CutRun]()
        var shift = total
        for i in range(len(self.geometry_edits[index].slots)):
            var count = self.geometry_edits[index].tails[i]
            if count > 0:
                var slot = self.geometry_edits[index].slots[i]
                var first = paint_position(self.layers[layer].slots,slot)+1
                runs.append(_CutRun(first,stop,shift,count))
                stop = first
                shift -= count

        if not undoing:
            # Open room once. Read from the front of the painting downwards.
            for _ in range(total):
                var gap = Mark(List[InkVertex](),0,layer)
                self._index_append(gap)
                self.marks.append(gap^)
            for run in runs:
                for j in range(run.stop-run.first):
                    var source = run.stop-1-j
                    self._slide_cut(layer,source,source+run.shift)
                for j in range(run.count):
                    var pos = run.first+run.shift-run.count+j
                    var slot = self.layers[layer].slots[pos]
                    var part = self.undone.pop()
                    swap(part,self.marks[slot])
                    var box = self.bounds(slot)
                    self.layers[layer].visibility.insert_box(pos,box)
        else:
            # Reverse the merge. Return extra buffers in exact stack order.
            for i in range(len(runs)):
                var run = runs[len(runs)-1-i]
                for j in range(run.count):
                    var pos = run.first+run.shift-1-j
                    var part = Mark(List[InkVertex](),0,layer)
                    swap(part,self.marks[self.layers[layer].slots[pos]])
                    self.undone.append(part^)
                for target in range(run.first,run.stop):
                    self._slide_cut(layer,target+run.shift,target)
            for _ in range(total):
                _ = self.layers[layer].slots.pop()
                _ = self.marks.pop()
            self.layers[layer].visibility.truncate(len(self.layers[layer].slots))
        self.layers[layer].visibility.finish_rotation(stop,len(self.layers[layer].slots))

    def simplify_stroke(mut self, slot: Int, mask: List[UInt8]) raises:
        if self.active or not 0 <= slot < len(self.marks):
            raise Error("Invalid pressure target")
        ref source = self.marks[slot]
        if source.hidden or source.filled or source.curve >= 0 or not self.editable(source.layer):
            raise Error("Select an editable pressure stroke")
        var cost = 512+24*source.points.capacity()
        if self.geometry_bytes+cost > GEOMETRY_HISTORY_BYTES:
            raise Error("Geometry history full")
        var points = selected_ink(source.points,mask)
        if len(points) >= len(source.points):
            raise Error("No removable samples")
        var first = Mark(points^,source.color,source.layer)
        first.placement = source.placement
        var slots: List[Int] = [slot]
        self._publish_stroke(slots^,first^,cost,EDIT_GEOMETRY)

    def detail_stroke(mut self, edit: WidthEdit, splits: List[WidthSplit]) raises:
        var slot = edit.slot
        if self.active or not 0 <= slot < len(self.marks):
            raise Error("Invalid pressure target")
        ref source = self.marks[slot]
        if source.hidden or source.filled or source.curve >= 0 or not self.editable(source.layer):
            raise Error("Select an editable pressure stroke")
        var cost = 512+24*max(source.points.capacity(),len(edit.widths))
        if self.geometry_bytes+cost > GEOMETRY_HISTORY_BYTES:
            raise Error("Geometry history full")
        var points = refine_widths(source.points,edit.widths,splits)
        var first = Mark(points^,source.color,source.layer)
        first.placement = source.placement
        var slots: List[Int] = [slot]
        self._publish_stroke(slots^,first^,cost,EDIT_GEOMETRY)

    def warp_stroke(mut self, slot: Int, var points: List[InkVertex]) raises:
        if self.active or not 0 <= slot < len(self.marks):
            raise Error("Invalid ink target")
        ref source = self.marks[slot]
        var n = len(source.points)
        if (source.hidden or source.filled or source.curve >= 0 or not self.editable(source.layer)
                or not 1 <= n <= len(points) <= WIDTH_LIMIT or (n == 1 and len(points) != 1)):
            raise Error("Select an editable pressure stroke")
        if points[0].width != source.points[0].width or points[len(points)-1].width != source.points[n-1].width:
            raise Error("Changed tip widths")
        # Original widths occur in order. Added samples interpolate between
        # adjacent widths, so a local extremum cannot disappear on replay.
        var next = 1
        var changed = n != len(points)
        for i in range(len(points)):
            ref p = points[i]
            if not (abs(p.x) <= 1e12 and abs(p.y) <= 1e12 and p.width > 0 and p.width <= 1e6):
                raise Error("Invalid warped sample")
            if i and next < n:
                var a = points[i-1].width
                var b = source.points[next].width
                if p.width == b:
                    next += 1
                elif not min(a,b) <= p.width <= max(a,b):
                    raise Error("Invalid interpolated width")
            elif i and p.width != source.points[n-1].width:
                raise Error("Unexpected width after last sample")
            if not changed:
                changed = p.x != source.points[i].x or p.y != source.points[i].y
        if next != n or not changed:
            raise Error("Incomplete ink warp")
        # Replay allocates exactly this many points. Match it before
        # accounting so growth during refinement cannot affect admission.
        var cost = 512+24*max(source.points.capacity(),len(points))
        if self.geometry_bytes+cost > GEOMETRY_HISTORY_BYTES:
            raise Error("Geometry history full")
        var compact = List[InkVertex](capacity=len(points))
        compact.extend(points^)
        var first = Mark(compact^,source.color,source.layer)
        first.placement = source.placement
        var slots: List[Int] = [slot]
        self._publish_stroke(slots^,first^,cost,EDIT_GEOMETRY)

    def _publish_stroke(mut self, var slots: List[Int], var first: Mark, cost: Int, kind: Int):
        var edit = GeometryEdit(slots^,List[Mark](),List[BezierPath](),List[CurveInfo](),Gradients(),cost,List[Int]())
        edit.marks.append(first^)
        self._record(kind)
        self.geometry_edits.append(edit^)
        self._exchange_geometry(self.geometry_cursor)
        self.geometry_cursor += 1
        self.geometry_bytes += cost

    def trim_stroke(mut self, slot: Int, span: TrimSpan) raises:
        """Replace the buffer. A second piece inherits the next paint position."""
        if self.active or not 0 <= slot < len(self.marks):
            raise Error("Invalid trim target")
        ref source = self.marks[slot]
        var layer = source.layer
        if source.hidden or source.filled or source.curve >= 0 or not self.editable(layer):
            raise Error("Select an editable pressure stroke")
        var pieces = trim_ink(source.points,span)
        var split = len(pieces.tail) != 0
        if split:
            # The appended tail moves behind every later object on its layer.
            # A single rotation also handles hidden objects and interleaved slots.
            ref slots = self.layers[layer].slots
            var start = paint_position(slots,slot)+1
            var end = len(slots)
            if len(self.marks) >= MAX_DRAWING_MARKS or end-start > STACK_LIMIT:
                raise Error("Too many marks above this stroke")
        var cost = 512+24*max(source.points.capacity(),pieces.primary.capacity())
        if self.geometry_bytes+cost > GEOMETRY_HISTORY_BYTES:
            raise Error("Geometry history full")
        var first = Mark(List[InkVertex](),source.color,layer)
        var second = Mark(List[InkVertex](),source.color,layer)
        swap(first.points,pieces.primary)
        swap(second.points,pieces.tail)
        first.placement = source.placement
        second.placement = source.placement
        var changed: List[Int] = [slot]
        self._publish_stroke(changed^,first^,cost,TRIM_SPLIT if split else EDIT_GEOMETRY)
        if split:
            self._index_append(second)
            self.marks.append(second^)
            self._place_trim_tail(False)

    def _place_trim_tail(mut self, undoing: Bool):
        var slot = self.geometry_edits[self.geometry_cursor-1].slots[0]
        if not undoing:
            # Appending caches local bounds. The inherited placement can be nonzero.
            self.refresh_bounds(len(self.marks)-1)
        var first = paint_position(self.layers[self.marks[slot].layer].slots,slot)+1
        self._rotate_tail(first,1,undoing)

    def replace_geometry(mut self, slots: List[Int], var stage: Studio, layer: Int) raises:
        """Exchange an already measured batch, preserving paint and object identities."""
        if (self.active or stage.active or not self.editable(layer) or not len(slots)
                or len(slots) != len(stage.marks) or len(stage.curves) != len(stage.curve_info)):
            raise Error("Invalid geometry batch")
        var previous = -1
        var count = 0
        # Include retained array capacity on either side of every exchange.
        var cost = 256+8*len(slots)+80*stage.marks.history_capacity()
        cost += 64*stage.curves.capacity()+64*stage.curve_info.capacity()+256*len(stage.gradients.rows)
        for i in range(len(slots)):
            var slot = slots[i]
            if not previous < slot < len(self.marks):
                raise Error("Invalid geometry slot")
            previous = slot
            ref old = self.marks[slot]
            ref new = stage.marks[i]
            if (old.layer != layer or old.hidden or new.layer != 0 or new.hidden or new.placement >= 0
                    or old.filled != new.filled or old.color != new.color or (old.curve < 0) != (new.curve < 0)):
                raise Error("Geometry cannot change paint, layer or kind")
            if old.curve < 0:
                if len(old.points) != len(new.points) or not len(new.points):
                    raise Error("Sample count changed")
                cost += 24*max(old.points.capacity(),new.points.capacity())
            else:
                var row = Int(old.curve)
                if (Int(new.curve) != count or count >= len(stage.curves)
                        or self.gradients.get(row).end != stage.gradients.get(count).end
                        or self.curve_info[row].outline != stage.curve_info[count].outline
                        or self.curves[row].closed != stage.curves[count].closed
                        or self.curves[row].count() != stage.curves[count].count()):
                    raise Error("Contour topology changed")
                cost += 56*max(self.curves[row]._knots.capacity(),stage.curves[count]._knots.capacity())
                count += 1
        if count != len(stage.curves) or self.geometry_bytes+cost > GEOMETRY_HISTORY_BYTES:
            raise Error("Geometry history full")
        var edit = GeometryEdit(slots.copy(),List[Mark](),List[BezierPath](),List[CurveInfo](),Gradients(),cost,List[Int]())
        edit.marks = stage.marks.take_history()
        swap(edit.curves,stage.curves)
        swap(edit.info,stage.curve_info)
        swap(edit.gradients,stage.gradients)
        self._record(EDIT_GEOMETRY)
        self.geometry_edits.append(edit^)
        self._exchange_geometry(self.geometry_cursor)
        self.geometry_cursor += 1
        self.geometry_bytes += cost

    def _outline(self, slot: Int) -> Bool:
        if not 0 <= slot < len(self.marks):
            return False
        ref mark = self.marks[slot]
        return (not self.active and mark.curve >= 0 and not mark.filled
                and not self.curves[Int(mark.curve)].compound() and not mark.hidden and self.editable(mark.layer))

    def can_combine(self, upper: Int, lower: Int) -> Bool:
        if self.active or not 0 <= lower < upper < len(self.marks):
            return False
        ref a = self.marks[upper]
        ref b = self.marks[lower]
        return (a.curve >= 0 and b.curve >= 0 and a.filled and b.filled
                and not a.hidden and not b.hidden and a.layer == b.layer and self.editable(a.layer))

    def make_compound(mut self, upper: Int, lower: Int, reverse: Bool) raises:
        """Adopt the back object's coordinates and paint. Retain both boundaries."""
        if not self.can_combine(upper,lower):
            raise Error("Need two editable closed fills")
        var a = self.offset(upper)
        var b = self.offset(lower)
        ref front = self.curves[Int(self.marks[upper].curve)]
        ref back = self.curves[Int(self.marks[lower].curve)]
        var path = BezierPath(MAX_PATH_KNOTS)
        for i in range(back.count()):
            path.append_knot(back._knots[i])
        if not back.compound():
            path.close_loop(0)
        # Reverse each loop, keeping the authored subpath order and handles.
        var start = 0
        for end in range(1,front.count()+1):
            if end == front.count() or front._knots[end-1].loop:
                for i in range(start,end):
                    var j = front.count()-end+i-start if reverse else i
                    path.append_knot(shifted(oriented(front,j,reverse),a.x-b.x,a.y-b.y))
                path.close_loop(back.count()+start)
                start = end
        path.even_odd = back.even_odd
        path.set_closed(True)
        path.validate_loops()
        self._commit_contour(lower,upper,path^,BezierPath())

    def _compound_row(self, slot: Int) raises -> Int:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0):
            raise Error("Need an editable path")
        var row = Int(self.marks[slot].curve)
        if not self.curves[row].compound():
            raise Error("Need multiple closed contours")
        return row

    def reverse_loop(mut self, slot: Int, vertex: Int) raises -> Int:
        var row = self._compound_row(slot)
        ref source = self.curves[row]
        if not 0 <= vertex < source.count():
            raise Error("Invalid contour vertex")
        var result = BezierPath(MAX_PATH_KNOTS)
        var start = 0
        var target = vertex
        while start < source.count():
            var part = source.contour(start)
            var reverse = start <= vertex < start+part.count()
            if reverse:
                target = start+part.count()-1-(vertex-start)
            for i in range(part.count()):
                result.append_knot(oriented(part,i,reverse))
            result.close_loop(start)
            start += part.count()
        result.even_odd = source.even_odd
        result.set_closed(True)
        self._commit_contour(slot,-1,result^,BezierPath())
        return target

    def break_apart(mut self, slot: Int) raises:
        """Stage all disjoint marks, then insert them next to the original in paint order."""
        var row = self._compound_row(slot)
        ref source = self.curves[row]
        var pieces = List[BezierPath]()
        var start = 0
        while start < source.count():
            var part = source.contour(start)
            start += part.count()
            pieces.append(part^)
        self._publish_pieces(slot,pieces^)

    def knife(mut self, slot: Int, var pieces: List[BezierPath]) raises:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0
                or not self.marks[slot].filled or not 2 <= len(pieces) <= MAX_PIECES):
            raise Error("Need an editable filled shape")
        ref source = self.curves[Int(self.marks[slot].curve)]
        if not source.closed or source.compound() or source.count() > MAX_SOURCE:
            raise Error("Choose one simple shape")
        var total = 0
        for index in range(len(pieces)):
            ref piece = pieces[index]
            total += piece.count()
            if (not piece.closed or piece.compound() or piece.even_odd != source.even_odd
                    or total > MAX_RESULT):
                raise Error("Invalid Knife pieces")
        self._publish_pieces(slot,pieces^)

    def _publish_pieces(mut self, slot: Int, var pieces: List[BezierPath]) raises:
        var row = Int(self.marks[slot].curve)
        ref source = self.curves[row]
        var layer = self.marks[slot].layer
        var first = paint_position(self.layers[layer].slots,slot)+1
        var paint = self.path_paint(slot)
        var path = BezierPath()
        swap(path,pieces[0])
        var info = measure_curve(path,paint.width,paint.filled,paint.outline)
        var cost = max(path._knots.capacity(),source._knots.capacity())+8
        var stage = Studio()
        for i in range(1,len(pieces)):
            var part = BezierPath()
            swap(part,pieces[i])
            cost += part._knots.capacity()+8
            stage.append_curve(part^,paint.color,paint.width,0,False,paint.filled,paint.outline,paint.ramp)
        var n = len(stage.marks)
        if (self.contour_cost+cost > CONTOUR_HISTORY or len(self.marks)+n > MAX_DRAWING_MARKS
                or self.curve_knots_used-source.count()+path.count()+stage.curve_knots_used > MAX_DOCUMENT_KNOTS
                or len(self.layers[layer].slots)-first+n > STACK_LIMIT):
            raise Error("Splitting exceeds edit limits")
        # New curves share the original immutable placement, including after redo.
        self._record(EDIT_CONTOUR)
        self.contours.append(ContourEdit(slot,-1,Int32(n),True,0,paint.filled,False,-1,
                                         List[InkVertex](),path^,info,cost,List[UInt16]()))
        self._exchange_contour(self.contour_cursor)
        self._install_group(stage^,layer)
        self._place_parts(self.contour_cursor,False)
        self.contour_cursor += 1
        self.contour_cost += cost

    def _place_parts(mut self, cursor: Int, undoing: Bool):
        var slot = self.contours[cursor].slot
        var n = Int(self.contours[cursor].appended)
        var back = Int(self.contours[cursor].back_parts)
        var lower = self.contours[cursor].hidden
        var layer = self.marks[slot].layer
        var first = paint_position(self.layers[layer].slots,slot)+1+back
        var second = paint_position(self.layers[layer].slots,lower)+1 if back else 0
        if not undoing:
            # Stage front extras first and back extras last. Insert the
            # back extras first, shifting the original front slot by back.
            for i in range(len(self.marks)-n,len(self.marks)):
                var original = lower if i >= len(self.marks)-back else slot
                if self.marks[original].placement >= 0:
                    self.marks[i].placement = self.marks[original].placement
                    self.refresh_bounds(i)
            if back:
                self._rotate_tail(second,back,False)
        if n > back:
            self._rotate_tail(first,n-back,undoing)
        if undoing and back:
            self._rotate_tail(second,back,True)

    def needs_linearization(self, upper: Int, lower: Int) -> Bool:
        return self.can_combine(upper,lower) and (curved(self.curves[Int(self.marks[upper].curve)])
            or curved(self.curves[Int(self.marks[lower].curve)]))

    def regions(self, upper: Int, lower: Int, scale: Float64) raises -> Faces:
        if not self.can_combine(upper,lower) or not 1e-6 <= scale <= 1e6:
            raise Error("Choose two filled paths")
        var p = self.offset(upper)
        var q = self.offset(lower)
        var tolerance: Float64 = 0.25/scale if self.needs_linearization(upper,lower) else 0
        if tolerance:
            try:
                return Faces(self.curves[Int(self.marks[upper].curve)],self.curves[Int(self.marks[lower].curve)],
                             q.x-p.x,q.y-p.y,tolerance,True)
            except:
                # Coincident edges and contacts can still have a valid linear
                # interpretation. The panel labels this conversion explicitly.
                pass
        return Faces(self.curves[Int(self.marks[upper].curve)],self.curves[Int(self.marks[lower].curve)],
                     q.x-p.x,q.y-p.y,tolerance)

    def build_shape(mut self, upper: Int, lower: Int, var path: BezierPath, duplicate: Bool,
                    curves: Bool = False) raises -> Int:
        if not self.can_combine(upper,lower):
            raise Error("Need two editable fills")
        if curves:
            if not path.closed or path.even_odd or not 2 <= path.count() <= MAX_BOOLEAN_VERTICES:
                raise Error("Invalid curved region")
        else:
            validate_boundary(path)
        if duplicate:
            var paint = self.path_paint(upper)
            var layer = self.marks[upper].layer
            var d = self.offset(upper)
            var copy = BezierPath(MAX_PATH_KNOTS)
            for k in path._knots:
                copy.append_knot(shifted(k,d.x,d.y))
            copy.set_closed(True)
            self.append_curve(copy^,paint.color,paint.width,layer,True,True,paint.outline,paint.ramp.shifted(d.x,d.y))
            return len(self.marks)-1
        self._commit_contour(upper,lower,path^,BezierPath())
        return upper

    def divide_preview(self, upper: Int, lower: Int, tolerance: Float64, curves: Bool = False) raises -> Division:
        if not self.can_combine(upper,lower):
            raise Error("Choose two filled paths on one editable layer")
        var p = self.offset(upper)
        var q = self.offset(lower)
        return Division(self.curves[Int(self.marks[upper].curve)],self.curves[Int(self.marks[lower].curve)],
                        q.x-p.x,q.y-p.y,tolerance,curves)

    def _divide(mut self, upper: Int, lower: Int, tolerance: Float64) raises -> Int:
        var parts = self.divide_preview(upper,lower,tolerance)
        return self.install_division(upper,lower,parts^)

    def install_division(mut self, upper: Int, lower: Int, var parts: Division) raises -> Int:
        if not self.can_combine(upper,lower):
            raise Error("Need two editable fills")
        parts.validate()
        var layer = self.marks[upper].layer
        var row = Int(self.marks[upper].curve)
        var back = len(parts.back)
        var n = len(parts.front)+back-1
        var first = paint_position(self.layers[layer].slots,lower if back else upper)+1
        if (len(self.marks)+n > MAX_DRAWING_MARKS or len(self.layers[layer].slots)-first+n > STACK_LIMIT):
            raise Error("Too many marks to divide in place")
        var paint = self.path_paint(upper)
        var path = BezierPath()
        swap(path,parts.front[0])
        var info = measure_curve(path,paint.width,True,paint.outline)
        var cost = max(path._knots.capacity(),self.curves[row]._knots.capacity())+8
        var stage = Studio()
        for side in range(2):
            ref pieces = parts.front if side == 0 else parts.back
            paint = self.path_paint(upper if side == 0 else lower)
            for i in range(1-side,len(pieces)):
                var piece = BezierPath()
                swap(piece,pieces[i])
                cost += piece._knots.capacity()+8
                stage.append_curve(piece^,paint.color,paint.width,0,False,True,paint.outline,paint.ramp)
        if (self.contour_cost+cost > CONTOUR_HISTORY or self.curve_knots_used-self.curves[row].count()
                +path.count()+stage.curve_knots_used > MAX_DOCUMENT_KNOTS):
            raise Error("Division exceeds edit limits")
        self._record(EDIT_CONTOUR)
        self.contours.append(ContourEdit(upper,lower,Int32(n),True,Int16(back),True,False,-1,
                                         List[InkVertex](),path^,info,cost,List[UInt16]()))
        self._exchange_contour(self.contour_cursor)
        self.slots.append(lower)
        self._set_join_hidden(lower,True)
        self._install_group(stage^,layer)
        self._place_parts(self.contour_cursor,False)
        self.contour_cursor += 1
        self.contour_cost += cost
        return self.layers[layer].slots[paint_position(self.layers[layer].slots,upper)+back]

    def mix_preview(self, upper: Int, lower: Int, op: BooleanOp, tolerance: Float64,
                    curves: Bool = False) raises -> BezierPath:
        if not self.can_combine(upper,lower):
            raise Error("Choose two filled paths on one editable layer")
        var target = lower if op == BooleanOp.MINUS_FRONT else upper
        var other = upper if target == lower else lower
        var p = self.offset(target)
        var q = self.offset(other)
        if curves:
            return combine_curves(self.curves[Int(self.marks[target].curve)],
                                  self.curves[Int(self.marks[other].curve)],q.x-p.x,q.y-p.y,op)
        return combine_polygons(self.curves[Int(self.marks[target].curve)],
                                self.curves[Int(self.marks[other].curve)],q.x-p.x,q.y-p.y,op,tolerance)

    def install_mix(mut self, upper: Int, lower: Int, op: BooleanOp, var path: BezierPath) raises -> Int:
        if (not self.can_combine(upper,lower) or not 0 <= op.value <= BooleanOp.EXCLUDE.value
                or not path.closed or path.even_odd or not 2 <= path.count() <= 2*MAX_BOOLEAN_VERTICES):
            raise Error("Invalid resolved Mix")
        var target = lower if op == BooleanOp.MINUS_FRONT else upper
        self._commit_contour(target,upper if target == lower else lower,path^,BezierPath())
        return target

    def boolean_paths(mut self, upper: Int, lower: Int, op: BooleanOp, tolerance: Float64 = 0) raises -> Int:
        if op == BooleanOp.DIVIDE:
            return self._divide(upper,lower,tolerance)
        var path = self.mix_preview(upper,lower,op,tolerance)
        var target = lower if op == BooleanOp.MINUS_FRONT else upper
        var other = upper if target == lower else lower
        self._commit_contour(target,other,path^,BezierPath())
        return target

    def join_ends(self, upper: Int, lower: Int) -> Int:
        if lower >= upper or not self._outline(upper) or not self._outline(lower):
            return -1
        ref a = self.marks[upper]
        ref b = self.marks[lower]
        var i = Int(a.curve)
        var j = Int(b.curve)
        if (a.layer != b.layer or a.color != b.color or self.curves[i].closed
                or self.curves[j].closed or self.curve_info[i].width != self.curve_info[j].width):
            return -1
        var p = self.offset(upper)
        var q = self.offset(lower)
        return nearest_ends(self.curves[i],self.curves[j],q.x-p.x,q.y-p.y)

    def join_outlines(mut self, upper: Int, lower: Int, ends: Int) raises:
        if self.join_ends(upper,lower) < 0:
            raise Error("Join matching open outlines on one layer")
        var p = self.offset(upper)
        var q = self.offset(lower)
        var joined = connect(self.curves[Int(self.marks[upper].curve)],
                             self.curves[Int(self.marks[lower].curve)],q.x-p.x,q.y-p.y,ends,MAX_PATH_KNOTS)
        self._commit_contour(upper,lower,joined^,BezierPath())

    def cut_outline(mut self, slot: Int, index: Int) raises:
        if not self._outline(slot):
            raise Error("Select an editable outline")
        var p = self.offset(slot)
        var a = BezierPath(MAX_PATH_KNOTS)
        var b = BezierPath(MAX_PATH_KNOTS)
        cut(self.curves[Int(self.marks[slot].curve)],index,p.x,p.y,a,b)
        self._commit_contour(slot,-1,a^,b^)

    def offset_path(mut self, slot: Int, distance: Int, duplicate: Bool) raises:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0
                or self.curves[Int(self.marks[slot].curve)].compound()):
            raise Error("Select an editable path")
        var delta = self.offset(slot)
        var path = parallel_path(self.curves[Int(self.marks[slot].curve)],distance,MAX_PATH_KNOTS,
                                 delta.x if duplicate else 0,delta.y if duplicate else 0)
        if duplicate:
            var paint = self.path_paint(slot)
            var layer = self.marks[slot].layer
            self.append_curve(path^,paint.color,paint.width,layer,True,paint.filled,paint.outline,paint.ramp.shifted(delta.x,delta.y))
        else:
            self._commit_contour(slot,-1,path^,BezierPath())

    def install_offset(mut self, slot: Int, var path: BezierPath, duplicate: Bool) raises:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0):
            raise Error("Select an editable path")
        ref source = self.curves[Int(self.marks[slot].curve)]
        if (not source.closed or not path.closed or source.even_odd != path.even_odd
                or source.count() > MAX_OFFSET_KNOTS or not 2 <= path.count() <= MAX_PARALLEL):
            raise Error("Invalid offset contour")
        var loops = 0
        for knot in source._knots:
            loops += Int(knot.loop != 0)
        for knot in path._knots:
            loops -= Int(knot.loop != 0)
        if loops:
            raise Error("Changed offset loop count")
        path.max_knots = MAX_PATH_KNOTS
        if not duplicate:
            self._commit_contour(slot,-1,path^,BezierPath())
            return
        var delta = self.offset(slot)
        for i in range(path.count()):
            var k = shifted(path._knots[i],delta.x,delta.y)
            if (max(abs(k.x),abs(k.y)) > _MAX_COORD or max(abs(k.in_x),abs(k.in_y)) > _MAX_COORD
                    or max(abs(k.out_x),abs(k.out_y)) > _MAX_COORD):
                raise Error("Offset copy too far from origin")
            path._knots[i] = k
        var paint = self.path_paint(slot)
        var layer = self.marks[slot].layer
        self.append_curve(path^,paint.color,paint.width,layer,True,paint.filled,paint.outline,
                          paint.ramp.shifted(delta.x,delta.y))

    def shape_corners(mut self, slot: Int, spec: CornerSpec) raises:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0):
            raise Error("Select an editable path")
        var limited = 0
        var path = corners(self.curves[Int(self.marks[slot].curve)],spec,limited,MAX_PATH_KNOTS)
        self._commit_contour(slot,-1,path^,BezierPath())

    def warp_path(mut self, slot: Int, var result: BezierPath) raises:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0):
            raise Error("Select an editable path")
        ref source = self.curves[Int(self.marks[slot].curve)]
        if (source.compound() != result.compound() or result.closed != source.closed
                or result.even_odd != source.even_odd or not source.count() <= result.count() <= MAX_PATH_KNOTS
                or result._knots == source._knots):
            raise Error("Invalid warp")
        if source.compound():
            result.validate_loops()
            var a = source.count()
            var b = result.count()
            while a and b:
                var before = Int(source._knots[a-1].loop)
                var after = Int(result._knots[b-1].loop)
                if after < before:
                    raise Error("Warp lost nodes")
                a -= before
                b -= after
            if a or b:
                raise Error("Warp changed contour count")
        # A warp can add knots, but cannot lose them from any loop.
        # Equal total counts therefore imply identical loop boundaries.
        if result.count() == source.count():
            var changed = 0
            for i in range(source.count()):
                changed += Int(source._knots[i] != result._knots[i])
            if changed*2 <= source.count():
                self._commit_sparse_warp(slot,result,changed)
                return
        self._commit_contour(slot,-1,result^,BezierPath())

    def _commit_sparse_warp(mut self, slot: Int, path: BezierPath, changed: Int) raises:
        var row = Int(self.marks[slot].curve)
        var filled = self.marks[slot].filled
        var info = measure_curve(path,self.curve_info[row].width,filled,self.curve_info[row].outline)
        var indices = List[UInt16](capacity=changed)
        var diff = BezierPath()
        diff._knots = List[BezierKnot](capacity=changed)
        for i in range(path.count()):
            if self.curves[row]._knots[i] != path._knots[i]:
                indices.append(UInt16(i))
                diff._knots.append(path._knots[i])
        # The contour budget uses 56-byte knot units (28 UInt16 indices).
        var cost = 8+diff._knots.capacity()+(indices.capacity()+27)//28
        if self.contour_cost+cost > CONTOUR_HISTORY:
            raise Error("Not enough contour history")
        self._record(EDIT_CONTOUR)
        self.contours.append(ContourEdit(slot,-1,0,False,0,filled,False,-1,
                                         List[InkVertex](),diff^,info,cost,indices^))
        self._exchange_contour(self.contour_cursor)
        self.contour_cursor += 1
        self.contour_cost += cost

    def extended_path(self, slot: Int, piece: BezierPath, at_start: Bool) raises -> BezierPath:
        if (not self._outline(slot) or piece.closed or piece.compound() or piece.count() < 2):
            raise Error("Extend an open outline")
        ref source = self.curves[Int(self.marks[slot].curve)]
        if source.closed or source.count()+piece.count()-1 > MAX_PATH_KNOTS:
            raise Error("Cannot extend this path")
        var join = source._knots[0 if at_start else source.count()-1]
        var contact = piece._knots[0]
        var end = piece._knots[piece.count()-1]
        if join.x != contact.x or join.y != contact.y or (join.x == end.x and join.y == end.y):
            raise Error("Extension must continue from the chosen end")
        # The added stroke always travels outwards. Only reverse that stroke.
        var result: BezierPath
        if at_start:
            result = connect(piece,source,0,0,1,MAX_PATH_KNOTS)
        else:
            result = connect(source,piece,0,0,0,MAX_PATH_KNOTS)
        result.even_odd = source.even_odd
        return result^

    def extend_path(mut self, slot: Int, piece: BezierPath, at_start: Bool) raises:
        var result = self.extended_path(slot,piece,at_start)
        self._commit_contour(slot,-1,result^,BezierPath())

    def replace_fill(mut self, slot: Int, var result: BezierPath) raises:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0
                or not self.marks[slot].filled):
            raise Error("Select an editable fill")
        ref source = self.curves[Int(self.marks[slot].curve)]
        if (not source.closed or source.count() > MAX_BOOLEAN_INPUT
                or not result.closed or result.even_odd != source.even_odd
                or not 2 <= result.count() <= MAX_BOOLEAN_VERTICES or result._knots == source._knots):
            raise Error("Invalid replacement fill")
        result.validate_loops()
        result.max_knots = MAX_PATH_KNOTS
        self._commit_contour(slot,-1,result^,BezierPath())

    def redraw_path(mut self, slot: Int, var result: BezierPath) raises:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0
                or self.curves[Int(self.marks[slot].curve)].compound()):
            raise Error("Select an editable path")
        ref source = self.curves[Int(self.marks[slot].curve)]
        if (result.compound() or source.closed != result.closed or not 2 <= result.count() <= MAX_PATH_KNOTS
                or result._knots == source._knots):
            raise Error("Invalid replacement")
        if not source.closed:
            for i in range(2):
                var p = source._knots[0 if i == 0 else source.count()-1]
                var q = result._knots[0 if i == 0 else result.count()-1]
                if p.x != q.x or p.y != q.y:
                    raise Error("Redraw moved an endpoint")
        self._commit_contour(slot,-1,result^,BezierPath())

    def simplify_path(mut self, slot: Int, var result: BezierPath) raises:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0
                or self.curves[Int(self.marks[slot].curve)].compound()):
            raise Error("Select an editable path")
        ref source = self.curves[Int(self.marks[slot].curve)]
        if (result.compound() or source.closed != result.closed or result.count() >= source.count()
                or result.count() < (3 if source.closed else 2)):
            raise Error("Invalid simplified path")
        # Fitting changes only handles. Every surviving anchor must still be
        # present in source order, including both ends of the authored contour.
        var pos = 0
        for i in range(result.count()):
            ref k = result._knots[i]
            if i == result.count()-1:
                pos = source.count()-1
            elif i > 0:
                while pos < source.count()-1 and (source._knots[pos].x != k.x or source._knots[pos].y != k.y):
                    pos += 1
                if pos == source.count()-1:
                    raise Error("Unexpected simplified node")
            if source._knots[pos].x != k.x or source._knots[pos].y != k.y:
                raise Error("Unexpected simplified endpoint")
            pos += 1
        self._commit_contour(slot,-1,result^,BezierPath())

    def can_dash(self, slot: Int) -> Bool:
        if self.active or not 0 <= slot < len(self.marks):
            return False
        ref mark = self.marks[slot]
        if mark.curve < 0 or mark.hidden or mark.filled or not self.editable(mark.layer):
            return False
        var row = Int(mark.curve)
        return not self.curves[row].compound() and 0.001 <= self.curve_info[row].width <= 256

    def expand_dashes(mut self, slot: Int, var result: BezierPath) raises:
        if (not self.can_dash(slot) or not result.closed or result.even_odd
                or not 3 <= result.count() <= MAX_PATH_KNOTS):
            raise Error("Invalid dash outline")
        self._commit_contour(slot,-1,result^,BezierPath(),True)

    def can_expand(self, slot: Int) -> Bool:
        if self.active or not 0 <= slot < len(self.marks):
            return False
        ref mark = self.marks[slot]
        if mark.hidden or mark.filled or not self.editable(mark.layer):
            return False
        if mark.curve >= 0:
            ref p = self.curves[Int(mark.curve)]
            return not p.compound() and p.count() <= OUTLINE_POINTS
        return 1 <= len(mark.points) <= OUTLINE_POINTS

    def outline_stroke(self, slot: Int, style: StrokeStyle = StrokeStyle(CapStyle.ROUND,JoinStyle.ROUND,4),
                       side: StrokeSide = StrokeSide.CENTER, markers: Markers = Markers.plain()) raises -> BezierPath:
        if not self.can_expand(slot):
            raise Error("Choose a shorter stroke")
        var row = Int(self.marks[slot].curve)
        if row < 0:
            if markers.active():
                raise Error("Markers require a uniform stroke")
            return stroke_outline(self.marks[slot].points,MAX_PATH_KNOTS)
        try:
            return styled_outline(self.curves[row],self.curve_info[row].width,style,MAX_PATH_KNOTS,side,markers)
        except:
            # Preserve the existing round silhouette for open curves with
            # tight bends, overlap or nonsmooth inner corners.
            if markers.active() or side != StrokeSide.CENTER or self.curves[row].closed or not style.valid() or style.cap != CapStyle.ROUND or style.join != JoinStyle.ROUND:
                raise Error("Cannot fit this stroke")
        var points = flatten_bezier(self.curves[row],0.05,1,self.curve_info[row].width,OUTLINE_POINTS)
        return stroke_outline(points,MAX_PATH_KNOTS)

    def expand_stroke(mut self, slot: Int, var result: BezierPath) raises:
        if not self.can_expand(slot) or not result.closed or not 3 <= result.count() <= OUTLINE_EDGES:
            raise Error("Invalid outline result")
        if self.marks[slot].curve >= 0:
            self._commit_contour(slot,-1,result^,BezierPath(),True)
            return
        self._replace_ink(slot,result^)

    def can_promote(self, slot: Int) -> Bool:
        # Recovery can run with a different current layer than the tool.
        if self.active or not 0 <= slot < len(self.marks):
            return False
        ref mark = self.marks[slot]
        return (not mark.hidden and self.editable(mark.layer) and mark.filled
                and mark.curve < 0 and 3 <= len(mark.points) <= MAX_PATH_KNOTS)

    def promote_fill(mut self, slot: Int) raises:
        """Keep the winding and paint. Omit only zero-length edges."""
        if not self.can_promote(slot):
            raise Error("Choose a short freehand fill")
        ref points = self.marks[slot].points
        var path = BezierPath(MAX_PATH_KNOTS)
        var end = len(points)
        while end > 1 and points[0].x == points[end-1].x and points[0].y == points[end-1].y:
            end -= 1
        for i in range(end):
            ref p = points[i]
            if i and p.x == points[i-1].x and p.y == points[i-1].y:
                continue
            path.append_line(p.x,p.y)
        path.set_closed(True)
        self._replace_ink(slot,path^)

    def to_ink(mut self, slot: Int, var points: List[InkVertex]) raises:
        """Replace one open path in paint order. Keep the curve for exact undo."""
        if self.active or not 0 <= slot < len(self.marks) or not 2 <= len(points) <= WIDTH_LIMIT:
            raise Error("Invalid pressure conversion")
        ref mark = self.marks[slot]
        var row = Int(mark.curve)
        if row < 0 or mark.hidden or mark.filled or not self.editable(mark.layer) or self.curves[row].closed:
            raise Error("Choose an open path")
        ref knots = self.curves[row]._knots
        if (points[0].x != knots[0].x or points[0].y != knots[0].y
                or points[len(points)-1].x != knots[len(knots)-1].x or points[len(points)-1].y != knots[len(knots)-1].y):
            raise Error("Path endpoints changed")
        for p in points:
            if not (abs(p.x) <= 1e12 and abs(p.y) <= 1e12 and p.width > 0 and p.width <= 1e6):
                raise Error("Invalid pressure sample")
        var cost = knots.capacity()+points.capacity()+8
        if self.contour_cost+cost > CONTOUR_HISTORY:
            raise Error("Not enough contour history")
        self._record(EDIT_CONTOUR)
        self.contours.append(ContourEdit(slot,-1,0,False,0,False,False,row,
                                         points^,BezierPath(),self.curve_info[row],cost,List[UInt16]()))
        self._exchange_contour(self.contour_cursor)
        self.contour_cursor += 1
        self.contour_cost += cost

    def _replace_ink(mut self, slot: Int, var result: BezierPath) raises:
        var cost = result._knots.capacity()+self.marks[slot].points.capacity()+8
        if self.contour_cost+cost > CONTOUR_HISTORY or self.curve_knots_used+result.count() > MAX_DOCUMENT_KNOTS:
            raise Error("Path conversion exceeds capacity")
        var info = measure_curve(result,1,True)
        self._record(EDIT_CONTOUR)
        var row = len(self.curves)
        self.curves.append(result^)
        self.curve_info.append(info)
        self.contours.append(ContourEdit(slot,-1,0,False,0,True,True,row,List[InkVertex](),BezierPath(),info,cost,List[UInt16]()))
        self._exchange_contour(self.contour_cursor)
        self.contour_cursor += 1
        self.contour_cost += cost

    def _exchange_contour(mut self, cursor: Int):
        var slot = self.contours[cursor].slot
        var row = Int(self.marks[slot].curve)
        ref edit = self.contours[cursor]
        swap(self.marks[slot].filled,edit.filled)
        if edit.ink_row >= 0:
            var delta = 1 if row < 0 else -1
            self.curve_knots_used += delta*self.curves[edit.ink_row].count()
            self.curve_samples_used += delta*edit.info.sample_count()
            self.marks[slot].curve = Int32(edit.ink_row if row < 0 else -1)
            swap(self.marks[slot].points,edit.ink)
            self.refresh_bounds(slot)
            return
        self.curve_samples_used += edit.info.sample_count()-self.curve_info[row].sample_count()
        if len(edit.indices):
            for i in range(len(edit.indices)):
                swap(edit.alternate._knots[i],self.curves[row]._knots[Int(edit.indices[i])])
            self.curves[row].revision += 1
        else:
            self.curve_knots_used += edit.alternate.count()-self.curves[row].count()
            edit.alternate.revision = self.curves[row].revision+1
            swap(edit.alternate,self.curves[row])
        swap(edit.info,self.curve_info[row])
        self.refresh_bounds(slot)

    def _commit_contour(mut self, slot: Int, hidden: Int, var path: BezierPath, var tail: BezierPath, expand: Bool = False) raises:
        var row = Int(self.marks[slot].curve)
        var layer = self.marks[slot].layer
        var width = self.curve_info[row].width
        var more = tail.count() > 0
        # Charge the larger side, including an appended tail retained on undo.
        var cost = max(path._knots.capacity(),self.curves[row]._knots.capacity())+tail._knots.capacity()+8
        if (self.contour_cost+cost > CONTOUR_HISTORY or (more and len(self.marks) >= MAX_DRAWING_MARKS)
                or self.curve_knots_used-self.curves[row].count()+path.count()+tail.count() > MAX_DOCUMENT_KNOTS):
            raise Error("Contour capacity exceeded")
        var filled = expand or self.marks[slot].filled
        var info = measure_curve(path,width,filled,self.curve_info[row].outline)
        var second = measure_curve(tail,width,False) if more else info
        # Every fallible step has completed. Reuse the append and erase stacks
        # so branching after undo releases exactly the retired curve-table tail.
        self._record(EDIT_CONTOUR)
        self.contours.append(ContourEdit(slot,hidden,Int32(Int(more)),False,0,filled,False,-1,List[InkVertex](),path^,info,cost,List[UInt16]()))
        self._exchange_contour(self.contour_cursor)
        self.contour_cursor += 1
        self.contour_cost += cost
        if hidden >= 0:
            self.slots.append(hidden)
            self._set_join_hidden(hidden,True)
        if more:
            var mark = Mark(List[InkVertex](),self.marks[slot].color,layer)
            mark.curve = Int32(len(self.curves))
            self.curve_knots_used += tail.count()
            self.curve_samples_used += second.sample_count()
            self.curves.append(tail^)
            self.curve_info.append(second)
            self._index_append(mark)
            self.marks.append(mark^)

    def _set_join_hidden(mut self, slot: Int, hide: Bool):
        self.marks[slot].hidden = hide
        var delta = 1 if hide else -1
        self.hidden_count += delta
        self.layers[self.marks[slot].layer].erased += delta

    def _apply_patch(mut self, slot: Int, patch: PathPatch, undo: Bool) -> Bool:
        var row = Int(self.marks[slot].curve)
        ref path = self.curves[row]
        var staged = BezierPath(MAX_PATH_KNOTS)
        staged._knots = path._knots.copy()
        staged.closed = path.closed
        staged.even_odd = path.even_odd
        staged.revision = path.revision
        patch.apply(staged, undo)
        return self._publish_path(slot, staged^)

    def patch_path(mut self, slot: Int, patch: PathPatch) -> Bool:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0
                or (self.marks[slot].filled and patch.kind == PathChange.OPEN)):
            return False
        ref path = self.curves[Int(self.marks[slot].curve)]
        if path.compound() or not patch.valid(path):
            return False
        var before = PathPatch.at(path, patch.index, patch.kind)
        if not self._apply_patch(slot, patch, False):
            return False
        self._record(PATCH_PATH)
        self.patches.append(PatchEdit(slot, before, patch))
        self.patch_cursor += 1
        return True

    def _apply_split(mut self, change: SegmentEdit, reverse: Bool) -> Bool:
        var slot = change.slot
        var row = Int(self.marks[slot].curve)
        ref original = self.curves[row]
        # Stage only this bounded path. Undo restores the original author bits,
        # even after intervening handle drags have changed the path revision.
        var path = BezierPath(MAX_PATH_KNOTS)
        path._knots = original._knots.copy()
        path.closed = original.closed
        path.even_odd = original.even_odd
        path.revision = original.revision
        var i = change.segment
        try:
            if reverse:
                if not path.delete_knot(i+1, False):
                    return False
                path._knots[i] = change.left
                path._knots[(i+1)%path.count()] = change.right
            else:
                _ = path.split(i, change.t)
            return self._publish_path(slot, path^)
        except:
            return False

    def _publish_path(mut self, slot: Int, var path: BezierPath) -> Bool:
        var row = Int(self.marks[slot].curve)
        try:
            var info = measure_curve(path, self.curve_info[row].width, self.marks[slot].filled, self.curve_info[row].outline)
            var used = self.curve_knots_used - self.curves[row].count() + path.count()
            if used > MAX_DOCUMENT_KNOTS:
                return False
            self.curve_samples_used += info.sample_count() - self.curve_info[row].sample_count()
            self.curve_knots_used = used
            self.curve_info[row] = info
            self.curves[row] = path^
            self.refresh_bounds(slot)
            return True
        except:
            return False

    def split_segment(mut self, slot: Int, segment: Int, t: Float64 = 0.5) -> Bool:
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve < 0):
            return False
        ref path = self.curves[Int(self.marks[slot].curve)]
        if path.compound() or not 0 <= segment < path.segment_count() or path.count() >= MAX_PATH_KNOTS:
            return False
        var change = SegmentEdit(slot, segment, t, path._knots[segment], path._knots[(segment+1)%path.count()])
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
            var info = measure_curve(path, self.curve_info[row].width, self.marks[slot].filled, self.curve_info[row].outline)
            self.curve_samples_used += info.sample_count() - self.curve_info[row].sample_count()
            self.curve_info[row] = info
        except:
            path._knots[index] = old
            return False
        path.revision += 1
        self.refresh_bounds(slot)
        return True

    def edit_knot(mut self, slot: Int, index: Int, var after: BezierKnot) -> Bool:
        if (self.active or not 0 <= slot < len(self.marks) or not after.valid()
                or self.marks[slot].hidden or not self.editable(self.marks[slot].layer)):
            return False
        var row = Int(self.marks[slot].curve)
        if row < 0 or not 0 <= index < self.curves[row].count():
            return False
        var before = self.curves[row]._knots[index]
        after.loop = before.loop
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
        if self.layers[mark.layer].visibility.count() == len(self.layers[mark.layer].slots):
            self._index_box(mark.layer,self.local_bounds(mark),offset)
        else:
            self.layers[mark.layer].slots.append(len(self.marks)+offset)

    def _index_box(mut self, id: Int, box: InkBounds, offset: Int):
        ref layer = self.layers[id]
        ref cache = layer.visibility
        if cache.count() == len(layer.slots):
            var held = cache.retained_bytes()
            var limit = VISIBILITY_BUDGET - self.visibility_bytes + held
            _ = cache.append(box, limit)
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

    def edit_widths(mut self, var edit: WidthEdit) -> Bool:
        var slot = edit.slot
        if (self.active or not 0 <= slot < len(self.marks) or self.marks[slot].hidden
                or not self.editable(self.marks[slot].layer) or self.marks[slot].curve >= 0
                or self.marks[slot].filled or not 1 <= len(edit.widths) <= WIDTH_LIMIT
                or len(edit.widths) != len(self.marks[slot].points)
                or self.profile_cost+edit.cost() > WIDTH_HISTORY):
            return False
        var changed = False
        for i in range(len(edit.widths)):
            var w = edit.widths[i]
            if not (w > 0 and w <= 1e6):
                return False
            changed = changed or w != self.marks[slot].points[i].width
        if not changed:
            return False
        self._record(EDIT_WIDTHS)
        self.profile_cost += edit.cost()
        edit.exchange(self.marks[slot].points)
        self.profiles.append(edit^)
        self.profile_cursor += 1
        self.refresh_bounds(slot)
        return True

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

    def _undo_append(mut self):
        var layer = self.marks[len(self.marks)-1].layer
        _ = self.layers[layer].slots.pop()
        self.layers[layer].visibility.truncate(len(self.layers[layer].slots))
        if self.marks[len(self.marks)-1].curve >= 0:
            var row = Int(self.marks[len(self.marks)-1].curve)
            self.curve_samples_used -= self.curve_info[row].sample_count()
            self.curve_knots_used -= self.curves[row].count()
        self.undone.append(self.marks.pop())

    def undo(mut self):
        if self.active or self.pixel_target >= 0 or self.cursor == 0:
            return
        self.cursor -= 1
        var count = self.history[self.cursor]
        if _appended(count):
            var first, n = _group_position(count)
            if first >= 0:
                self._rotate_tail(first,n,True)
            for _ in range(n):
                self._undo_append()
            if count < BRUSH_GROUP:
                self._set_join_hidden(self.slots[self.hidden_count-1],False)
        elif count == EDIT_CLIP:
            for _ in range(self.clips[self.clip_cursor-1].initial_marks):
                self._undo_append()
            self._apply_clip(True)
        elif count == TRANSFER_MARKS:
            self._return_to_layer()
        elif count == EDIT_STACK:
            self.stack_cursor -= 1
            self.stack_cost -= self.stacks[self.stack_cursor].cost()
            self._rotate_stack(self.stack_cursor,True)
        elif count == EDIT_PAINT:
            self.paint_cursor -= 1
            self._exchange_paint(self.paint_cursor)
        elif count == EDIT_GEOMETRY or count == TRIM_SPLIT or count == CUT_INK:
            if count == CUT_INK:
                self._cut_tails(self.geometry_cursor-1,True)
            elif count == TRIM_SPLIT:
                self._place_trim_tail(True)
                self._undo_append()
            self.geometry_cursor -= 1
            self.geometry_bytes -= self.geometry_edits[self.geometry_cursor].charge
            self._exchange_geometry(self.geometry_cursor)
        elif count == EDIT_CONTOUR:
            self.contour_cursor -= 1
            var i = self.contour_cursor
            self.contour_cost -= self.contours[i].charge
            if self.contours[i].in_place:
                self._place_parts(i,True)
            self._exchange_contour(i)
            for _ in range(Int(self.contours[i].appended)):
                self._undo_append()
            var hidden = self.contours[i].hidden
            if hidden >= 0:
                self._set_join_hidden(hidden,False)
        elif count == EDIT_WIDTHS:
            self.profile_cursor -= 1
            var slot = self.profiles[self.profile_cursor].slot
            self.profile_cost -= self.profiles[self.profile_cursor].cost()
            self.profiles[self.profile_cursor].exchange(self.marks[slot].points)
            self.refresh_bounds(slot)
        elif count == RECOLOR_MARKS:
            self.color_cursor -= 1
            self.colors[self.color_cursor].apply(self.marks,self.curve_info,self.gradients,True)
            self.color_cost -= self.colors[self.color_cursor].cost()
        elif count == PATCH_PATH:
            var edit = self.patches[self.patch_cursor-1]
            if not self._apply_patch(edit.slot, edit.before, True):
                self.cursor += 1
                return
            self.patch_cursor -= 1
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
        elif (count == EDIT_PIXELS or count == MOVE_PIXELS or count == REPLACE_PIXELS
              or count == SET_MASK or count == TOGGLE_MASK or count == APPLY_MASK
              or count == INVERT_MASK or count == PAINT_MASK or count == EDIT_EFFECTS or count == BAKE_EFFECTS):
            self.pixel_cursor -= 1
            self._restore_pixels(count,True)
        elif count == EDIT_SELECTION:
            self.selections._restore(True)
        elif count == ADD_PIXELS or count == DUPLICATE_PIXELS:
            _ = self.layers.pop()
            self.pixel_count -= 1
            if count == DUPLICATE_PIXELS:
                self.pixel_cursor -= 1
                self.current_layer = self.pixel_edits[self.pixel_cursor].layer
            else:
                self.current_layer = len(self.layers)-1
        elif count == EDIT_LAYER:
            self.layer_cursor -= 1
            var change = self.layer_edits[self.layer_cursor]
            if change.source >= 0:
                self.order._move(change.target,change.source)
            elif change.added:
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

    def _redo_append(mut self):
        var mark = self.undone.pop()
        if mark.curve >= 0:
            self.curve_samples_used += self.curve_info[Int(mark.curve)].sample_count()
            self.curve_knots_used += self.curves[Int(mark.curve)].count()
        self._index_append(mark)
        self.marks.append(mark^)

    def redo(mut self):
        if self.active or self.pixel_target >= 0 or not self.can_redo():
            return
        var count = self.history[self.cursor]
        if _appended(count):
            var first, n = _group_position(count)
            for _ in range(n):
                self._redo_append()
            if first >= 0:
                self._rotate_tail(first,n,False)
            if count < BRUSH_GROUP:
                self._set_join_hidden(self.slots[self.hidden_count],True)
        elif count == EDIT_CLIP:
            self._apply_clip(False)
            for _ in range(self.clips[self.clip_cursor-1].initial_marks):
                self._redo_append()
        elif count == TRANSFER_MARKS:
            self._send_to_layer()
        elif count == EDIT_STACK:
            self.stack_cost += self.stacks[self.stack_cursor].cost()
            self._rotate_stack(self.stack_cursor,False)
            self.stack_cursor += 1
        elif count == EDIT_PAINT:
            self._exchange_paint(self.paint_cursor)
            self.paint_cursor += 1
        elif count == EDIT_GEOMETRY or count == TRIM_SPLIT or count == CUT_INK:
            self.geometry_bytes += self.geometry_edits[self.geometry_cursor].charge
            self._exchange_geometry(self.geometry_cursor)
            self.geometry_cursor += 1
            if count == CUT_INK:
                self._cut_tails(self.geometry_cursor-1,False)
            elif count == TRIM_SPLIT:
                self._redo_append()
                self._place_trim_tail(False)
        elif count == EDIT_CONTOUR:
            var i = self.contour_cursor
            self.contour_cursor += 1
            self.contour_cost += self.contours[i].charge
            self._exchange_contour(i)
            for _ in range(Int(self.contours[i].appended)):
                self._redo_append()
            if self.contours[i].in_place:
                self._place_parts(i,False)
            var hidden = self.contours[i].hidden
            if hidden >= 0:
                self._set_join_hidden(hidden,True)
        elif count == EDIT_WIDTHS:
            var slot = self.profiles[self.profile_cursor].slot
            self.profile_cost += self.profiles[self.profile_cursor].cost()
            self.profiles[self.profile_cursor].exchange(self.marks[slot].points)
            self.profile_cursor += 1
            self.refresh_bounds(slot)
        elif count == RECOLOR_MARKS:
            self.colors[self.color_cursor].apply(self.marks,self.curve_info,self.gradients,False)
            self.color_cost += self.colors[self.color_cursor].cost()
            self.color_cursor += 1
        elif count == PATCH_PATH:
            var edit = self.patches[self.patch_cursor]
            if not self._apply_patch(edit.slot, edit.after, False):
                return
            self.patch_cursor += 1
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
        elif (count == EDIT_PIXELS or count == MOVE_PIXELS or count == REPLACE_PIXELS
              or count == SET_MASK or count == TOGGLE_MASK or count == APPLY_MASK
              or count == INVERT_MASK or count == PAINT_MASK or count == EDIT_EFFECTS or count == BAKE_EFFECTS):
            self._restore_pixels(count,False)
            self.pixel_cursor += 1
        elif count == DUPLICATE_PIXELS:
            self._show_duplicate()
        elif count == EDIT_SELECTION:
            self.selections._restore(False)
        elif count == ADD_PIXELS:
            self._show_plane()
        elif count == EDIT_LAYER:
            var change = self.layer_edits[self.layer_cursor]
            if change.source >= 0:
                self.order._move(change.source,change.target)
            elif change.added:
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


struct DrawingSvgProjection(Movable):
    """Visible projection only, into an already-open canonical SvgStream.

    Public for testing plain-vs-editable projection identity. It finishes the
    root and flushes the stream. max_points counts classify+emit, max_marks
    bounds visited slots/empty layers. Hidden layers are skipped altogether.
    """
    var layer: Int
    var position: Int
    var active: Bool
    var cursor: SvgMarkCursor
    var pen: Optional[BezierSvgCursor]
    var done: Bool
    var last_points: Int
    var last_marks: Int

    def __init__(out self) raises:
        self.layer = 0
        self.position = 0
        self.active = False
        self.cursor = SvgMarkCursor(1,0)
        self.pen = None
        self.done = False
        self.last_points = 0
        self.last_marks = 0

    def advance[S: SvgByteSink](mut self, mut stream: SvgStream[S], studio: Studio,
                               max_points: Int = 256, max_marks: Int = 64) raises -> Bool:
        studio.require_vectors()
        return self._vectors(stream,studio,max_points,max_marks)

    def _vectors[S: SvgByteSink](mut self, mut stream: SvgStream[S], studio: Studio,
                                max_points: Int, max_marks: Int) raises -> Bool:
        self.last_points = 0
        self.last_marks = 0
        while self.last_marks<max_marks:
            if self.done:
                return True
            if self.layer == len(studio.layers):
                stream.finish_page()
                self.done = True
                return True
            var id = studio.order.at(self.layer)
            ref layer = studio.layers[id]
            if not layer.style.visible:
                self.layer += 1
                self.last_marks += 1
                continue
            if layer.plane >= 0:
                return False
            if not stream.layer_open:
                if layer.boundary.count():
                    if self.last_points >= max_points:
                        return False
                    if not self.pen:
                        stream._emit(String('<defs><clipPath clipPathUnits="userSpaceOnUse" id="inkClip',id+1,'">'))
                        self.pen = BezierSvgCursor(layer.boundary,255,filled=True)
                        self.pen.value().clipping = True
                    var complete = self.pen.value().advance(stream,layer.boundary,max_points-self.last_points)
                    self.last_points += self.pen.value().last_segments
                    if not complete:
                        return False
                    self.pen = None
                    stream._emit('</clipPath></defs>\n')
                stream.begin_layer(id,layer.style.opacity,layer.boundary.count() > 0,layer.style.mode)
            if self.position == len(layer.slots):
                stream.end_layer()
                self.layer += 1
                self.position = 0
                self.last_marks += 1
                continue
            var slot = layer.slots[self.position]
            if slot<0 or slot>=len(studio.marks) or studio.marks[slot].layer != id:
                raise Error("Invalid drawing display list")
            ref mark = studio.marks[slot]
            if mark.hidden:
                self.position += 1
                self.last_marks += 1
                continue
            if not self.active:
                if (Int(mark.placement) >= len(studio.placements)
                        or Int(mark.curve) >= len(studio.curves)
                        or Int(mark.curve) >= len(studio.curve_info)):
                    raise Error("Invalid SVG mark reference")
                var offset = studio.offset(slot)
                if mark.curve >= 0:
                    self.pen = Optional(BezierSvgCursor(studio.curves[Int(mark.curve)],mark.color,
                                        studio.curve_info[Int(mark.curve)].width,mark.filled,offset.x,offset.y,
                                        studio.curve_info[Int(mark.curve)].outline,studio.gradients.get(Int(mark.curve))))
                else:
                    self.cursor = SvgMarkCursor(len(mark.points),mark.color,offset.x,offset.y,mark.filled)
                self.active = True
            var budget = max_points-self.last_points
            if budget<=0:
                return False
            var done: Bool
            if self.pen:
                done = self.pen.value().advance(stream,studio.curves[Int(mark.curve)],budget)
                self.last_points += self.pen.value().last_segments
                if done:
                    self.pen = None
            else:
                done = self.cursor.advance(stream,mark.points,budget)
                self.last_points += self.cursor.last_classified+self.cursor.last_emitted
            if not done:
                return False
            self.active = False
            self.position += 1
            self.last_marks += 1
        return False


struct PlainSvgProjection(Movable):
    """Visible SVG shared by plain export and editable model verification."""
    var vectors: DrawingSvgProjection
    var pixels: Optional[SvgPixels]
    var width: Int
    var height: Int

    def __init__(out self, width: Float64, height: Float64) raises:
        self.vectors = DrawingSvgProjection()
        self.pixels = None
        self.width = pixel_extent(width)
        self.height = pixel_extent(height)

    def advance[S: SvgByteSink](mut self, mut stream: SvgStream[S], studio: Studio,
                               max_points: Int = 256, max_marks: Int = 64) raises -> Bool:
        self.vectors.last_points = 0
        self.vectors.last_marks = 0
        if self.vectors.layer < len(studio.layers):
            var id = studio.order.at(self.vectors.layer)
            ref layer = studio.layers[id]
            if layer.style.visible and layer.plane >= 0:
                ref plane = studio.planes[layer.plane]
                var origin = layer.origin
                if not self.pixels:
                    if layer.boundary.count() or len(layer.slots):
                        raise Error("Invalid pixel layer")
                    stream.begin_layer(id,layer.style.opacity,False,layer.style.mode)
                    self.pixels = SvgPixels(plane,origin.x,origin.y,self.width,self.height)
                if self.pixels.value().advance(stream,plane,origin.x,origin.y):
                    self.pixels = None
                    stream.end_layer()
                    self.vectors.layer += 1
                return False
        return self.vectors._vectors(stream,studio,max_points,max_marks)


struct _SvgText(SvgByteSink):
    var text: String

    def __init__(out self):
        self.text = String()

    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        # The visible projection emits only ASCII, even at chunk boundaries.
        self.text += String(from_utf8_lossy=data)
        return len(data)


def _projected_svg(studio: Studio, width: Float64, height: Float64) raises -> String:
    var stream = SvgStream[_SvgText](_SvgText(),exact=True,compact_integrals=True)
    stream.begin_page(width,height)
    var projection = PlainSvgProjection(width,height)
    while not projection.advance(stream,studio):
        pass
    var result = String()
    swap(result,stream.sink.text)
    return result^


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


def plain_svg(studio: Studio, width: Float64, height: Float64) raises -> String:
    """In-memory SVG. Use PlainSvgProjection directly for large drawings."""
    if studio.has_pixels():
        return _projected_svg(studio,width,height)
    # Preserve legacy ink spelling for the independent raster and size
    # comparisons. Curves have knots instead of points. Clips also need the
    # layer machinery used by the editor, even if no Pen marks are visible.
    for index in range(len(studio.layers)):
        ref visible = studio.layers[index]
        if not visible.style.visible:
            continue
        if visible.boundary.count():
            return _projected_svg(studio,width,height)
        if len(studio.curves):
            for position in range(len(visible.slots)):
                var slot = visible.slots[position]
                if not 0 <= slot < len(studio.marks):
                    raise Error("Invalid drawing display list")
                ref source = studio.marks[slot]
                if not source.hidden and source.curve >= 0:
                    return _projected_svg(studio,width,height)
    var result = String('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ',
                        width, " ", height, '">\n')
    for i in range(len(studio.layers)):
        ref layer = studio.layers[studio.order.at(i)]
        if not layer.style.visible:
            continue
        var grouped = len(studio.layers) > 1 or layer.style.grouped()
        if grouped:
            result += String('<g opacity="',Float64(layer.style.opacity)/100,'"')
            if layer.style.mode != BlendMode.NORMAL:
                result += String(' style="mix-blend-mode:',layer.style.mode.css(),'"')
            result += ">\n"
        for position in range(len(layer.slots)):
            var slot = layer.slots[position]
            if not 0 <= slot < len(studio.marks) or studio.marks[slot].layer != studio.order.at(i):
                raise Error("Invalid drawing display list")
            if not studio.marks[slot].hidden:
                ref mark = studio.marks[slot]
                if mark.curve >= 0 or not len(mark.points) or Int(mark.placement) >= len(studio.placements):
                    raise Error("Invalid SVG ink mark")
                var delta = studio.offset(slot)
                if delta.x != 0 or delta.y != 0:
                    result += String('<g transform="translate(',delta.x,' ',delta.y,')">')
                _svg_mark(result, mark)
                if delta.x != 0 or delta.y != 0:
                    result += "</g>\n"
        if grouped:
            result += "</g>\n"
    result += "</svg>\n"
    return result^
