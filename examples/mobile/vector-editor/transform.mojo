"""Stage an affine map for exchange or copy, including placement and stroke policy."""
from std.collections import List
from std.math import isfinite
from moxi_vector.affine import Affine, WidthPolicy, Pivot
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath, BezierKnot
from moxi_vector.studio import Studio, Mark, MAX_PATH_KNOTS, MAX_DRAWING_MARKS, MAX_DOCUMENT_KNOTS
from moxi_vector.visibility import InkBounds
import replica


# Apply journals the matrix and slot numbers. It never encodes a copy of
# every mark. Allow a full point budget of dots, still bounded by undo.
comptime APPLY_MARKS = replica.COPY_POINTS
comptime APPLY_SOURCE_BYTES = 3*1024*1024


struct TransformLimits(ImplicitlyCopyable):
    var max_marks: Int
    var max_geometry: Int
    var max_bytes: Int

    def __init__(out self, max_marks: Int = replica.COPY_MARKS,
                 max_geometry: Int = replica.COPY_POINTS,
                 max_bytes: Int = replica.COPY_BYTES):
        self.max_marks = max_marks
        self.max_geometry = max_geometry
        self.max_bytes = max_bytes

    @staticmethod
    def apply() -> Self:
        return Self(APPLY_MARKS,replica.COPY_POINTS,APPLY_SOURCE_BYTES)

    def valid(self, replacing: Bool = False) -> Bool:
        return (1 <= self.max_marks <= (APPLY_MARKS if replacing else replica.COPY_MARKS)
                and 1 <= self.max_geometry <= replica.COPY_POINTS
                and replica.HEADER < self.max_bytes <= (APPLY_SOURCE_BYTES if replacing else replica.COPY_BYTES))


@fieldwise_init
struct SelectionExtent(ImplicitlyCopyable):
    var box: InkBounds
    var fits_copy: Bool


def selection_bounds(source: Studio, slots: List[Int],
                     limits: TransformLimits = TransformLimits(),
                     replacing: Bool = False, layer: Int = -1) raises -> InkBounds:
    return measure_selection(source,slots,limits,replacing,layer).box


def measure_selection(source: Studio, slots: List[Int], limits: TransformLimits,
                      replacing: Bool, layer: Int = -1) raises -> SelectionExtent:
    """World width-expanded selection box and copy capacity from one scan."""
    var target = source.current_layer if layer == -1 else layer
    if (not limits.valid(replacing) or source.active or not 0 < len(slots) <= limits.max_marks
            or not source.editable(target) or (not replacing and len(source.marks)+len(slots) > MAX_DRAWING_MARKS)):
        raise Error("Invalid transform selection")
    var previous = -1
    var result = InkBounds.empty()
    var geometry = 0
    var knots = 0
    var upper_bytes = replica.HEADER
    for slot in slots:
        if (not previous < slot < len(source.marks) or source.marks[slot].hidden
                or source.marks[slot].layer != target):
            raise Error("Transform requires ordered editable current-layer marks")
        previous = slot
        ref mark = source.marks[slot]
        if mark.curve >= 0:
            var count = source.curves[Int(mark.curve)].count()
            if not 2 <= count <= MAX_PATH_KNOTS:
                raise Error("Invalid source curve")
            geometry += count
            knots += count
            upper_bytes += 64+56*count+(40 if source.gradients.get(Int(mark.curve)).end else 0)
        else:
            if not len(mark.points):
                raise Error("Empty source mark")
            geometry += len(mark.points)
            upper_bytes += 20+24*len(mark.points)
        if (geometry > limits.max_geometry or upper_bytes > limits.max_bytes
                or (not replacing and source.curve_knots_used+knots > MAX_DOCUMENT_KNOTS)):
            raise Error("Transform exceeds author geometry or byte budget")
        var box = source.bounds(slot)
        if not box.valid():
            raise Error("Invalid source bounds")
        result = result.union(box)
    var fits_copy = (len(slots) <= replica.COPY_MARKS and upper_bytes <= replica.COPY_BYTES
                     and len(source.marks)+len(slots) <= MAX_DRAWING_MARKS
                     and source.curve_knots_used+knots <= MAX_DOCUMENT_KNOTS)
    return SelectionExtent(result,fits_copy)


def selection_transform(source: Studio, slots: List[Int], angle_degrees: Float64,
                        scale: Float64 = 1, width_policy: WidthPolicy = WidthPolicy.SCALE,
                        limits: TransformLimits = TransformLimits()) raises -> Affine:
    var box = selection_bounds(source,slots,limits)
    return Affine(angle_degrees,scale,box.x0+(box.x1-box.x0)/2,
                      box.y0+(box.y1-box.y0)/2,width_policy)


def stage_transform(source: Studio, slots: List[Int], transform: Affine,
                    limits: TransformLimits = TransformLimits(),
                    replacing: Bool = False, layer: Int = -1,
                    allow_identity: Bool = False,
                    pivots: List[Pivot] = List[Pivot]()) raises -> Studio:
    """All-or-nothing private staging; publish only after encoding succeeds.

    The caller owns document serialization with mutation. Construct transforms
    through Affine; changing its public fields bypasses validation.
    """
    _ = selection_bounds(source,slots,limits,replacing,layer)
    # Revalidate scalar fields and rebuild coefficients; stale cached values
    # or manually changed fields cannot sneak past construction validation.
    var t = Affine(transform.angle,transform.scale,transform.pivot_x,
                       transform.pivot_y,transform.width_policy,transform.translate_x,transform.translate_y,
                       transform.axes)
    if t.identity() and not allow_identity:
        raise Error("Identity transform creates no copy")
    if len(pivots) and len(pivots) != len(slots):
        raise Error("Expected one pivot per mark")
    var stage = Studio()
    var total = 0
    for index in range(len(slots)):
        var slot = slots[index]
        if len(pivots):
            t = t.around(pivots[index])
        ref original = source.marks[slot]
        var offset = source.offset(slot)
        if original.curve >= 0:
            var row = Int(original.curve)
            ref path = source.curves[row]
            var width = t.width(source.curve_info[row].width)
            if not isfinite(width) or not (width > 0 and width <= 1e6):
                raise Error("Transformed curve width exceeds limits")
            var transformed = BezierPath(MAX_PATH_KNOTS)
            transformed._knots.reserve(path.count())
            for k in path._knots:
                var anchor = t.point(k.x+offset.x,k.y+offset.y)
                var incoming = t.point(k.in_x+offset.x,k.in_y+offset.y)
                var outgoing = t.point(k.out_x+offset.x,k.out_y+offset.y)
                transformed.append_knot(BezierKnot(anchor.x,anchor.y,incoming.x,incoming.y,
                                                 outgoing.x,outgoing.y,k.outgoing,k.loop))
            transformed.set_closed(path.closed)
            transformed.even_odd = path.even_odd
            stage.append_curve(transformed^,original.color,width,0,
                               record=False,filled=original.filled,
                               outline=source.curve_info[row].outline,
                               ramp=source.gradients.get(row).transformed(t,offset.x,offset.y))
            total += path.count()
        else:
            var points = List[InkVertex](capacity=len(original.points))
            for p in original.points:
                var q = t.point(p.x+offset.x,p.y+offset.y)
                points.append(InkVertex(q.x,q.y,t.width(p.width)))
            var mark = Mark(points^,original.color,0,original.filled)
            replica.validate(mark)
            total += len(mark.points)
            stage.append_mark(mark^)
        if total+stage.curve_samples_used > limits.max_geometry:
            raise Error("Transformed flattening exceeds geometry budget")
    return stage^


def encode_transform(stage: Studio, layer: Int,
                     limits: TransformLimits = TransformLimits()) raises -> List[UInt8]:
    if not limits.valid() or not 0 <= layer < 64 or not 0 < len(stage.marks) <= limits.max_marks:
        raise Error("Invalid transform destination")
    var data = replica.encode(stage,layer)
    if len(data)>limits.max_bytes:
        raise Error("Transform exceeds journal budget")
    return data^


def apply_transform(mut source: Studio, slots: List[Int], transform: Affine,
                    limits: TransformLimits = TransformLimits()) raises -> List[UInt8]:
    """Convenience synchronous commit, one append-group undo, returns journal.

    Production host should stage, encode, persist, then append_group itself so
    persistence failure can be handled before document publication.
    """
    var stage = stage_transform(source,slots,transform,limits)
    var frame = encode_transform(stage,source.current_layer,limits)
    source.append_group(stage^,source.current_layer)
    return frame^
