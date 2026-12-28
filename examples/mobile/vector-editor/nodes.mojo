"""Direct point and pressure-width editing. Preview is reversible until release."""
from moxi_vector.ink import InkSample, InkVertex
from moxi_vector.hit_probe import HitProbe
from moxi_vector.studio import Studio
from moxi_vector.reshape import Tangent, link_handle, PathChange, PathPatch, bend_segment
from moxi_vector.bezier import BezierKnot, PathLocation, locate_segment

comptime ANCHOR = 0
comptime IN_HANDLE = 1
comptime OUT_HANDLE = 2
comptime EDGE = 3
comptime BODY = 4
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
    var pinned: Bool
    var picked: Int
    var revision: UInt64
    var edge_origin: PathPatch
    var insertion: PathLocation
    var panel: Bool
    var tangent: Tangent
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
        self.pinned = False
        self.picked = -1
        self.revision = 0
        self.edge_origin = PathPatch(PathChange.PAIR,0,BezierKnot.anchor(0,0),BezierKnot.anchor(0,0))
        self.insertion = PathLocation.missed()
        self.panel = False
        self.tangent = Tangent.FREE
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

    def deselect(mut self):
        self.picked = -1
        self.pinned = False
        self.slot = -1
        self.panel = False
        self.tangent = Tangent.FREE
        self.insertion = PathLocation.missed()

    def clear_target(mut self):
        self.insertion = PathLocation.missed()

    def can_cycle(self, studio: Studio) -> Bool:
        return (not self.active and self.picked == self.slot and self.revision == studio.revision
                and studio.can_touch(self.slot))

    def behind(self, studio: Studio) raises -> HitProbe:
        if not self.can_cycle(studio):
            raise Error("Tap to select an object first")
        return HitProbe(studio,self.origin.x,self.origin.y,self.slot,Float64(HIT_RADIUS)/self.scale)

    def select_behind(mut self, studio: Studio, slot: Int):
        if self.can_cycle(studio) and studio.can_touch(slot):
            var point = self.origin
            self.begin(studio,point,self.scale,slot)
            self.active = False

    def begin(mut self, studio: Studio, point: InkSample, scale: Float64, forced: Int = -1):
        self.clear_target()
        self.picked = -1
        self.origin = point
        self.scale = scale
        self.active = True
        self.resizing = False
        self.moved = False
        var radius = Float64(HIT_RADIUS)/scale
        self.grip = ANCHOR
        if forced < 0 and self.slot >= 0 and studio.marks[self.slot].curve >= 0:
            ref curve = studio.curves[Int(studio.marks[self.slot].curve)]
            self.knot = curve._knots[self.vertex]
            var delta = studio.offset(self.slot)
            var x = point.x-delta.x
            var y = point.y-delta.y
            var d = min(radius*radius,(x-self.knot.x)**2+(y-self.knot.y)**2)
            for i in range(IN_HANDLE,OUT_HANDLE+1):
                if not curve.uses_handle(self.vertex,i == IN_HANDLE):
                    continue
                var hx = self.knot.in_x if i == IN_HANDLE else self.knot.out_x
                var hy = self.knot.in_y if i == IN_HANDLE else self.knot.out_y
                var distance = (x-hx)**2+(y-hy)**2
                if distance < d:
                    self.grip = i
                    d = distance
            if self.grip != ANCHOR:
                return
        elif forced < 0 and self.slot >= 0 and not studio.marks[self.slot].filled:
            var chosen = studio.offset(self.slot).apply(studio.marks[self.slot].points[self.vertex])
            var dx = point.x-chosen.x-self.direction*Float64(GRIP_OFFSET)/scale
            var dy = point.y-chosen.y
            self.resizing = dx*dx+dy*dy <= radius*radius
        if not self.resizing:
            var prior = self.slot
            var anchor = self.vertex
            self.tangent = Tangent.FREE if prior < 0 else self.tangent
            # Keep the entire pinned object editable through its cover.
            # A tap outside its hit area restores front-to-back picking.
            if forced >= 0:
                self.slot = forced
                self.pinned = True
            elif (not self.pinned or not studio.can_touch(prior)
                    or not mark_hit(studio,prior,InkSweep(point.x,point.y,point.x,point.y,radius))):
                self.pinned = False
                self.slot = pick_mark(studio, point, radius)
            self.revision = studio.revision
            self.picked = self.slot
            if self.slot != prior:
                self.panel = False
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
                if prior != self.slot or anchor != self.vertex:
                    self.tangent = Tangent.FREE
                if distance > radius*radius:
                    self.grip = BODY
                    if path.compound():
                        return
                    self.insertion = locate_segment(path,point.x-delta.x,point.y-delta.y,radius,0.04/scale)
                    if self.insertion.segment >= 0:
                        self.grip = EDGE
                        self.edge_origin = PathPatch.at(path,self.insertion.segment,PathChange.PAIR)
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
            if self.grip == BODY:
                return False
            if self.grip == EDGE:
                var next = self.edge_origin
                if (dx*dx+dy*dy)*self.scale*self.scale >= 4:
                    next = bend_segment(next,self.insertion.t,dx,dy)
                if not next.valid(studio.curves[row]):
                    return False
                if not self.moved:
                    studio.refresh_bounds(self.slot,transient=True)
                    self.moved = True
                next.apply(studio.curves[row],False)
                return True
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
                if self.grip != ANCHOR:
                    link_handle(k, self.grip == IN_HANDLE, self.tangent)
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
        self.picked = -1
        if self.active and self.slot >= 0:
            var row = Int(studio.marks[self.slot].curve)
            if row >= 0 and self.grip == EDGE:
                if self.moved:
                    self.edge_origin.apply(studio.curves[row],False)
                self.clear_target()
            elif row >= 0:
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
            if self.grip == BODY:
                return False
            if self.grip == EDGE:
                if not self.moved:
                    if self.panel:
                        self.clear_target()
                    return False
                var patch = PathPatch.at(studio.curves[row],self.edge_origin.index,PathChange.PAIR)
                self.edge_origin.apply(studio.curves[row],False)
                self.clear_target()
                if studio.patch_path(self.slot,patch):
                    self.tangent = Tangent.FREE
                    self.knot = studio.curves[row]._knots[self.vertex]
                    return True
                studio.refresh_bounds(self.slot)
                return False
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
