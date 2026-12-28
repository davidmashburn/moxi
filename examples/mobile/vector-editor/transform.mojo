"""Optional similarity copies through Studio's existing group journal.

Source marks remain untouched. World-space placement is baked into all author
vertices and cubic handles, with an explicit stroke-width policy. No new mark
kind, retained tessellation, host dependency or journal record is introduced.
"""
from std.collections import List
from std.math import cos, sin, floor, isfinite
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath, BezierKnot
from moxi_vector.studio import Studio, Mark, MAX_PATH_KNOTS, MAX_DRAWING_MARKS, MAX_DOCUMENT_KNOTS
from moxi_vector.visibility import InkBounds
import replica


@fieldwise_init
struct WidthPolicy(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime SCALE = Self(0)
    comptime KEEP = Self(1)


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

    def valid(self) -> Bool:
        return (1 <= self.max_marks <= replica.COPY_MARKS
                and 1 <= self.max_geometry <= replica.COPY_POINTS
                and replica.HEADER < self.max_bytes <= replica.COPY_BYTES)


struct Similarity(ImplicitlyCopyable):
    var angle: Float64
    var scale: Float64
    var pivot_x: Float64
    var pivot_y: Float64
    var width_policy: WidthPolicy
    var _cos: Float64
    var _sin: Float64

    def __init__(out self, angle_degrees: Float64, scale: Float64 = 1,
                 pivot_x: Float64 = 0, pivot_y: Float64 = 0,
                 width_policy: WidthPolicy = WidthPolicy.SCALE) raises:
        if (not isfinite(angle_degrees) or abs(angle_degrees) > 360000
                or not isfinite(scale) or not 1e-6 <= scale <= 1e6
                or not isfinite(pivot_x) or abs(pivot_x) > 1e12
                or not isfinite(pivot_y) or abs(pivot_y) > 1e12
                or (width_policy != WidthPolicy.SCALE and width_policy != WidthPolicy.KEEP)):
            raise Error("Invalid similarity transform")
        self.angle = angle_degrees-floor(angle_degrees/360)*360
        self.scale = scale
        self.pivot_x = pivot_x
        self.pivot_y = pivot_y
        self.width_policy = width_policy
        # Keep integer-coordinate quarter turns free of trigonometric noise.
        if self.angle == 0:
            self._cos, self._sin = 1, 0
        elif self.angle == 90:
            self._cos, self._sin = 0, 1
        elif self.angle == 180:
            self._cos, self._sin = -1, 0
        elif self.angle == 270:
            self._cos, self._sin = 0, -1
        else:
            var radians = self.angle*(3.14159265358979323846/180)
            self._cos, self._sin = cos(radians), sin(radians)

    def identity(self) -> Bool:
        return self.angle == 0 and self.scale == 1

    def width(self, value: Float64) -> Float64:
        return value*self.scale if self.width_policy == WidthPolicy.SCALE else value

    def point(self, x: Float64, y: Float64) -> InkVertex:
        var dx = x-self.pivot_x
        var dy = y-self.pivot_y
        return InkVertex(self.pivot_x+self.scale*(self._cos*dx-self._sin*dy),
                         self.pivot_y+self.scale*(self._sin*dx+self._cos*dy),0)

    def inverse(self, x: Float64, y: Float64) -> InkVertex:
        var dx = (x-self.pivot_x)/self.scale
        var dy = (y-self.pivot_y)/self.scale
        return InkVertex(self.pivot_x+self._cos*dx+self._sin*dy,
                         self.pivot_y-self._sin*dx+self._cos*dy,0)


def selection_bounds(source: Studio, slots: List[Int],
                     limits: TransformLimits = TransformLimits()) raises -> InkBounds:
    """World width-expanded selection box. Sorted unique current-layer slots."""
    if (not limits.valid() or source.active or not 0 < len(slots) <= limits.max_marks
            or len(source.marks)+len(slots) > MAX_DRAWING_MARKS):
        raise Error("Invalid transform selection")
    var previous = -1
    var result = InkBounds.empty()
    var geometry = 0
    var knots = 0
    var upper_bytes = replica.HEADER
    for slot in slots:
        if slot <= previous or not source.can_touch(slot):
            raise Error("Transform requires ordered editable current-layer marks")
        previous = slot
        ref mark = source.marks[slot]
        if mark.curve >= 0:
            var count = source.curves[Int(mark.curve)].count()
            if not 2 <= count <= MAX_PATH_KNOTS:
                raise Error("Invalid source curve")
            geometry += count
            knots += count
            upper_bytes += 64+56*count
        else:
            if not len(mark.points):
                raise Error("Empty source mark")
            geometry += len(mark.points)
            upper_bytes += 20+24*len(mark.points)
        if (geometry > limits.max_geometry or upper_bytes > limits.max_bytes
                or source.curve_knots_used+knots > MAX_DOCUMENT_KNOTS):
            raise Error("Transform exceeds author geometry or byte budget")
        var box = source.bounds(slot)
        if not box.valid():
            raise Error("Invalid source bounds")
        result = result.union(box)
    return result


def selection_transform(source: Studio, slots: List[Int], angle_degrees: Float64,
                        scale: Float64 = 1, width_policy: WidthPolicy = WidthPolicy.SCALE,
                        limits: TransformLimits = TransformLimits()) raises -> Similarity:
    var box = selection_bounds(source,slots,limits)
    return Similarity(angle_degrees,scale,box.x0+(box.x1-box.x0)/2,
                      box.y0+(box.y1-box.y0)/2,width_policy)


def stage_transform(source: Studio, slots: List[Int], transform: Similarity,
                    limits: TransformLimits = TransformLimits()) raises -> Studio:
    """All-or-nothing private staging; publish only after encoding succeeds.

    The caller owns document serialization with mutation. Construct transforms
    through Similarity; changing its public fields bypasses validation.
    """
    _ = selection_bounds(source,slots,limits)
    # Revalidate scalar fields and rebuild coefficients; stale cached values
    # or manually changed fields cannot sneak past construction validation.
    var t = Similarity(transform.angle,transform.scale,transform.pivot_x,
                       transform.pivot_y,transform.width_policy)
    if t.identity():
        raise Error("Identity transform creates no copy")
    var stage = Studio()
    var total = 0
    for slot in slots:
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
                                                 outgoing.x,outgoing.y,k.outgoing))
            transformed.set_closed(path.closed)
            stage.append_curve(transformed^,original.color,width,0,
                               record=False,filled=original.filled)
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
    if not limits.valid() or not 0 <= layer < 64:
        raise Error("Invalid transform destination")
    var data = replica.encode(stage,layer)
    if len(data)>limits.max_bytes:
        raise Error("Transform exceeds journal budget")
    return data^


def apply_transform(mut source: Studio, slots: List[Int], transform: Similarity,
                    limits: TransformLimits = TransformLimits()) raises -> List[UInt8]:
    """Convenience synchronous commit, one append-group undo, returns journal.

    Production host should stage, encode, persist, then append_group itself so
    persistence failure can be handled before document publication.
    """
    var stage = stage_transform(source,slots,transform,limits)
    var frame = encode_transform(stage,source.current_layer,limits)
    source.append_group(stage^,source.current_layer)
    return frame^
