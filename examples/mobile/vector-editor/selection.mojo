"""Bounded lasso and reversible move preview. One release is one edit."""
from moxi import app_host as h
from moxi_vector.ink import InkSample
from moxi_vector.studio import Studio
from moxi_vector.visibility import InkBounds
from moxi_vector.lasso import Lasso, LassoSelection, LassoScan, LASSO_MAX_RESULTS
from recovery import Recovery
from pen import emit_path

comptime OUTLINE = UInt32(0x225DD8FF)
comptime HALO = UInt32(0xFFFFFFFF)


struct Selection(Movable):
    var enabled: Bool
    var rectangular: Bool
    var active: Bool
    var moving: Bool
    var failed: Bool
    var pending: Optional[LassoScan]
    var loop: Lasso
    var result: LassoSelection
    var origin: InkSample
    var scale: Float64
    var dx: Float64
    var dy: Float64

    def __init__(out self):
        self.enabled = False
        self.rectangular = False
        self.active = False
        self.moving = False
        self.failed = False
        self.pending = None
        self.loop = Lasso()
        self.result = LassoSelection()
        self.origin = InkSample(0, 0, 0)
        self.scale = 1
        self.dx = 0
        self.dy = 0

    def cancel(mut self):
        self.active = False
        self.moving = False
        self.failed = False
        self.pending = None
        self.loop.clear()
        self.dx = 0
        self.dy = 0

    def clear(mut self):
        self.cancel()
        self.result = LassoSelection()

    def begin(mut self, point: InkSample, scale: Float64):
        self.cancel()
        self.active = True
        self.origin = point
        self.scale = scale
        var r = 12/scale
        var box = self.result.bounds
        self.moving = (len(self.result.slots) > 0 and box.x0-r <= point.x <= box.x1+r
                       and box.y0-r <= point.y <= box.y1+r)
        if not self.moving:
            self.failed = not self.loop.append(point.x, point.y)

    def drag(mut self, point: InkSample, end: Bool):
        if self.failed or not point.valid():
            return
        if self.moving:
            self.dx = point.x-self.origin.x
            self.dy = point.y-self.origin.y
            if (self.dx*self.dx+self.dy*self.dy)*self.scale*self.scale < 4:
                self.dx = 0
                self.dy = 0
            return
        if self.rectangular:
            self.loop.clear()
            self.failed = not self.loop.append(self.origin.x, self.origin.y)
            if abs(point.x-self.origin.x)*self.scale >= 2 and abs(point.y-self.origin.y)*self.scale >= 2:
                self.failed = not (self.loop.append(point.x, self.origin.y)
                                   and self.loop.append(point.x, point.y)
                                   and self.loop.append(self.origin.x, point.y))
            return
        var last = self.loop.vertex(self.loop.count()-1)
        var x = point.x-last.x
        var y = point.y-last.y
        if end or (x*x+y*y)*self.scale*self.scale >= 4:
            self.failed = not self.loop.append(point.x, point.y)

    def finish(mut self, mut studio: Studio, mut journal: Recovery) -> Bool:
        self.active = False
        if self.failed:
            self.loop.clear()
            return False
        if self.moving:
            self.moving = False
            if (journal.admit_move(len(self.result.slots))
                    and studio.move_marks(self.result.slots, self.dx, self.dy)):
                journal.move(self.result.slots, self.dx, self.dy)
                var b = self.result.bounds
                self.result.bounds = InkBounds(b.x0+self.dx, b.y0+self.dy, b.x1+self.dx, b.y1+self.dy)
                self.dx = 0
                self.dy = 0
                return True
            self.dx = 0
            self.dy = 0
            return False
        try:
            self.pending = Optional(LassoScan(studio, self.loop, LASSO_MAX_RESULTS))
        except:
            self.failed = True
            self.loop.clear()
        return False

    def advance(mut self, studio: Studio) -> Bool:
        if not self.pending:
            return False
        try:
            if not self.pending.value().advance(studio, self.loop):
                return True
            self.result = self.pending.value().take_result()
        except:
            self.failed = True
        self.pending = None
        self.loop.clear()
        return False

    def overlay(self, studio: Studio, x: Float32, y: Float32, scale: Float32):
        if self.loop.count() >= 2:
            var a = self.loop.vertex(0)
            h.path_begin()
            h.path_move(x+scale*Float32(a.x), y+scale*Float32(a.y))
            for i in range(1,self.loop.count()):
                var next = self.loop.vertex(i)
                h.path_line(x+scale*Float32(next.x), y+scale*Float32(next.y))
            h.path_close()
            h.path_paint(OUTLINE, 0.08, OUTLINE, 1.75, 1)
        if not len(self.result.slots):
            return
        var b = self.result.bounds
        var x0 = x+scale*Float32(b.x0+self.dx)-5
        var y0 = y+scale*Float32(b.y0+self.dy)-5
        var width = scale*Float32(b.x1-b.x0)+10
        var height = scale*Float32(b.y1-b.y0)+10
        h.stroke_rounded_rect(x0, y0, width, height, 4, 4, HALO)
        h.stroke_rounded_rect(x0, y0, width, height, 4, 1.75, OUTLINE)
        # Show a bounded moving outline. The committed image stays cached
        # throughout the gesture, even when the selection includes thousands.
        if not self.moving or (self.dx == 0 and self.dy == 0):
            return
        var remaining = 1024
        h.path_begin()
        for slot in self.result.slots:
            if remaining <= 0:
                break
            ref points = studio.marks[slot].points
            var placed = studio.offset(slot)
            var tx = x+scale*Float32(placed.x+self.dx)
            var ty = y+scale*Float32(placed.y+self.dy)
            var row = Int(studio.marks[slot].curve)
            if row >= 0:
                var cost = studio.curves[row].count()
                if cost > remaining:
                    break
                emit_path(studio.curves[row], tx, ty, scale)
                remaining -= cost
                continue
            var p = points[0]
            h.path_move(tx+scale*Float32(p.x), ty+scale*Float32(p.y))
            if len(points) == 1:
                h.path_line(tx+scale*Float32(p.x)+1, ty+scale*Float32(p.y))
            remaining -= 1
            for i in range(1, len(points), max(1,len(points)//128)):
                if remaining <= 0:
                    break
                h.path_line(tx+scale*Float32(points[i].x), ty+scale*Float32(points[i].y))
                remaining -= 1
            if studio.marks[slot].filled:
                h.path_close()
        h.path_paint(OUTLINE, 0, OUTLINE, 2, 0.8)
