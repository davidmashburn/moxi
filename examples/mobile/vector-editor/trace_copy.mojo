"""Trace one freehand stroke as an independent constant-width Pen path."""
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierKnot, BezierPath
from moxi_vector.smooth import SmoothCursor, SmoothOptions, WidthMode
from moxi_vector.studio import MAX_PATH_KNOTS, Studio

comptime COPY_OFFSET = 16.0
comptime FIT_SLICE_NS = 1_500_000


@fieldwise_init
struct FittedCopy(Movable):
    var path: BezierPath
    var color: UInt32
    var width: Float64
    var anchor: Int

    def publish(deinit self, mut studio: Studio) raises -> Int:
        var anchor = self.anchor
        studio.append_curve(self.path^, self.color, self.width, studio.current_layer)
        return anchor


struct TraceCopy(Movable):
    var slot: Int
    var vertex: Int
    var scale: Float64
    var cursor: SmoothCursor

    def __init__(out self, studio: Studio, slot: Int, vertex: Int, scale: Float64) raises:
        if not studio.can_touch(slot):
            raise Error("Select an unlocked stroke")
        ref source = studio.marks[slot]
        if source.curve >= 0 or source.filled or not 0 <= vertex < len(source.points):
            raise Error("Choose a freehand stroke")
        self.slot = slot
        self.vertex = vertex
        self.scale = scale
        # A variable-width original remains intact. The selected sample
        # determines the constant width and survives as an exact anchor.
        var options = SmoothOptions(zoom=scale, min_reduction=1,
            width_mode=WidthMode.CENTERLINE_ONLY, centerline_width=source.points[vertex].width)
        var keep = List[Int]()
        keep.append(vertex)
        self.cursor = SmoothCursor(source.points, keep, options, studio.revision)

    def advance(mut self, studio: Studio) raises -> Bool:
        if not studio.can_touch(self.slot):
            raise Error("Selection unavailable")
        var stop = perf_counter_ns()+FIT_SLICE_NS
        while True:
            if self.cursor.advance(studio.marks[self.slot].points, studio.revision, 1024):
                return True
            if perf_counter_ns() >= stop:
                return False

    def prepare(mut self, studio: Studio) raises -> FittedCopy:
        if not studio.can_touch(self.slot) or not self.cursor.advance(
                studio.marks[self.slot].points, studio.revision, 0):
            raise Error("Selection changed")
        var result = self.cursor.take()
        var anchor = -1
        var offset = studio.offset(self.slot)
        var dx = offset.x+COPY_OFFSET/self.scale
        var dy = offset.y+COPY_OFFSET/self.scale
        var path = BezierPath(MAX_PATH_KNOTS)
        for i in range(result.path.count()):
            var k = result.path._knots[i]
            if result.source_indices[i] == self.vertex:
                anchor = i
            path.append_knot(BezierKnot(k.x+dx, k.y+dy, k.in_x+dx, k.in_y+dy,
                                       k.out_x+dx, k.out_y+dy, k.outgoing,k.loop))
        if anchor < 0:
            raise Error("Missing source anchor")
        var color = studio.marks[self.slot].color
        return FittedCopy(path^, color, result.width, anchor)
