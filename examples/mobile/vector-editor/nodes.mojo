"""Direct point and pressure-width editing. Preview is reversible until release."""
from moxi_vector.ink import InkSample, InkVertex
from moxi_vector.studio import Studio
from moxi_vector.bezier import BezierKnot

comptime ANCHOR = 0
comptime IN_HANDLE = 1
comptime OUT_HANDLE = 2
from moxi_vector.pick import InkSweep, mark_hit, sweep_bounds

comptime GRIP_OFFSET = 42
comptime HIT_RADIUS = 14


def pick_mark(studio: Studio, point: InkSample, radius: Float64) -> Int:
    var sweep = InkSweep(point.x, point.y, point.x, point.y, radius)
    var view = sweep_bounds(sweep)
    ref layer = studio.layers[studio.current_layer]
    var pos = len(layer.slots)
    while pos > 0:
        pos = layer.visibility.previous_candidate(pos, view)
        if pos < 0:
            break
        var slot = layer.slots[pos]
        if (pos >= layer.visibility.count() and studio.marks[slot].curve >= 0
                and view.valid() and not studio.bounds(slot).overlaps(view)):
            continue
        if studio.can_touch(slot) and mark_hit(studio, slot, sweep):
            return slot
    return -1


struct Nodes(ImplicitlyCopyable):
    var selected: Bool
    var active: Bool
    var slot: Int
    var vertex: Int
    var resizing: Bool
    var moved: Bool
    var initial: InkVertex
    var knot: BezierKnot
    var grip: Int
    var origin: InkSample
    var direction: Float64
    var scale: Float64

    def __init__(out self):
        self.selected = False
        self.active = False
        self.slot = -1
        self.vertex = 0
        self.resizing = False
        self.moved = False
        self.initial = InkVertex(0, 0, 1)
        self.knot = BezierKnot.anchor(0,0)
        self.grip = ANCHOR
        self.origin = InkSample(0, 0, 0)
        self.direction = 1
        self.scale = 1

    def begin(mut self, studio: Studio, point: InkSample, scale: Float64):
        self.origin = point
        self.scale = scale
        self.active = True
        self.resizing = False
        self.moved = False
        var radius = Float64(HIT_RADIUS)/scale
        self.grip = ANCHOR
        if self.slot >= 0 and studio.marks[self.slot].curve >= 0:
            self.knot = studio.curves[Int(studio.marks[self.slot].curve)]._knots[self.vertex]
            var delta = studio.offset(self.slot)
            var x = point.x-delta.x
            var y = point.y-delta.y
            var d = min(radius*radius,(x-self.knot.x)**2+(y-self.knot.y)**2)
            for i in range(IN_HANDLE,OUT_HANDLE+1):
                var hx = self.knot.in_x if i == IN_HANDLE else self.knot.out_x
                var hy = self.knot.in_y if i == IN_HANDLE else self.knot.out_y
                var distance = (x-hx)**2+(y-hy)**2
                if distance < d:
                    self.grip = i
                    d = distance
            if self.grip != ANCHOR:
                return
        elif self.slot >= 0 and not studio.marks[self.slot].filled:
            var chosen = studio.offset(self.slot).apply(studio.marks[self.slot].points[self.vertex])
            var dx = point.x-chosen.x-self.direction*Float64(GRIP_OFFSET)/scale
            var dy = point.y-chosen.y
            self.resizing = dx*dx+dy*dy <= radius*radius
        if not self.resizing:
            self.slot = pick_mark(studio, point, radius)
            if self.slot < 0:
                return
            var distance = Float64(1e30)
            var delta = studio.offset(self.slot)
            var row = Int(studio.marks[self.slot].curve)
            if row >= 0:
                ref path = studio.curves[row]
                for i in range(path.count()):
                    var k = path._knots[i]
                    var dx = k.x+delta.x-point.x
                    var dy = k.y+delta.y-point.y
                    if dx*dx+dy*dy < distance:
                        distance = dx*dx+dy*dy
                        self.vertex = i
                        self.knot = k
                return
            ref points = studio.marks[self.slot].points
            for i in range(len(points)):
                var dx = points[i].x+delta.x-point.x
                var dy = points[i].y+delta.y-point.y
                if dx*dx+dy*dy < distance:
                    distance = dx*dx+dy*dy
                    self.vertex = i
        self.initial = studio.marks[self.slot].points[self.vertex]

    def drag(mut self, mut studio: Studio, point: InkSample) -> Bool:
        if self.slot < 0 or not point.valid():
            return False
        var dx = point.x-self.origin.x
        var dy = point.y-self.origin.y
        var row = Int(studio.marks[self.slot].curve)
        if row >= 0:
            var k = self.knot
            if (dx*dx+dy*dy)*self.scale*self.scale >= 4:
                if self.grip == ANCHOR:
                    k.x += dx
                    k.y += dy
                if self.grip != OUT_HANDLE:
                    k.in_x += dx
                    k.in_y += dy
                if self.grip != IN_HANDLE:
                    k.out_x += dx
                    k.out_y += dy
            if not k.valid() or k == studio.curves[row]._knots[self.vertex]:
                return False
            if not self.moved:
                studio.refresh_bounds(self.slot, transient=True)
                self.moved = True
            studio.curves[row]._knots[self.vertex] = k
            studio.curves[row].revision += 1
            return True
        var next = self.initial
        if (dx*dx+dy*dy)*self.scale*self.scale >= 4:
            if self.resizing:
                next.width = max(Float64(0.1), min(Float64(1e6), next.width+self.direction*dx))
            else:
                next.x += dx
                next.y += dy
        if abs(next.x) > 1e12 or abs(next.y) > 1e12:
            return False
        ref current = studio.marks[self.slot].points[self.vertex]
        if next.x == current.x and next.y == current.y and next.width == current.width:
            return False
        if not self.moved:
            studio.refresh_bounds(self.slot, transient=True)
            self.moved = True
        studio.marks[self.slot].points[self.vertex] = next
        return True

    def cancel(mut self, mut studio: Studio):
        if self.active and self.slot >= 0:
            var row = Int(studio.marks[self.slot].curve)
            if row >= 0:
                studio.curves[row]._knots[self.vertex] = self.knot
                studio.curves[row].revision += 1
            else:
                studio.marks[self.slot].points[self.vertex] = self.initial
            if self.moved:
                studio.refresh_bounds(self.slot)
        self.active = False

    def finish(mut self, mut studio: Studio) -> Bool:
        self.active = False
        if self.slot < 0:
            return False
        var row = Int(studio.marks[self.slot].curve)
        if row >= 0:
            var knot = studio.curves[row]._knots[self.vertex]
            studio.curves[row]._knots[self.vertex] = self.knot
            studio.curves[row].revision += 1
            if studio.edit_knot(self.slot,self.vertex,knot):
                return True
            if self.moved:
                studio.refresh_bounds(self.slot)
            return False
        var after = studio.marks[self.slot].points[self.vertex]
        studio.marks[self.slot].points[self.vertex] = self.initial
        var changed = studio.edit_point(self.slot, self.vertex, after)
        if not changed and self.moved:
            studio.refresh_bounds(self.slot)
        return changed
