"""Bounded lasso and reversible move preview. One release is one edit."""
from moxi import app_host as h
from moxi_vector.ink import InkSample
from moxi_vector.studio import Studio
from moxi_vector.visibility import InkBounds
from moxi_vector.lasso import Lasso, LassoSelection, LassoScan, LASSO_MAX_RESULTS
from recovery import Recovery
from moxi import tool_icons as icons
import stamp_panel as stamp_ui
import palette_panel as palette_ui
from arrange_panel import ArrangePanel
from moxi_vector.selection_set import Combine, SetMerge, SelectionBoxes, MAX_INDICATORS, collect_boxes
from pen import emit_path

comptime OUTLINE = UInt32(0x225DD8FF)
comptime HALO = UInt32(0xFFFFFFFF)


def _brackets(box: InkBounds, x: Float32, y: Float32, scale: Float32, dx: Float64, dy: Float64):
    var left = x + scale*Float32(box.x0+dx) - 1
    var top = y + scale*Float32(box.y0+dy) - 1
    var right = x + scale*Float32(box.x1+dx) + 1
    var bottom = y + scale*Float32(box.y1+dy) + 1
    var w = min(Float32(9), (right-left)*0.35)
    var hgt = min(Float32(9), (bottom-top)*0.35)
    for i in range(4):
        var cx = right if i & 1 != 0 else left
        var cy = bottom if i & 2 != 0 else top
        h.path_move(cx + (-w if i & 1 != 0 else w), cy)
        h.path_line(cx, cy)
        h.path_line(cx, cy + (-hgt if i & 2 != 0 else hgt))


struct Selection(Movable):
    var mode: Combine
    var merging: Optional[SetMerge]
    var layout: ArrangePanel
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
        self.mode = Combine.REPLACE
        self.merging = None
        self.layout = ArrangePanel()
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
        self.mode = Combine.REPLACE
        self.active = False
        self.moving = False
        self.failed = False
        self.merging = None
        self.pending = None
        self.loop.clear()
        self.dx = 0
        self.dy = 0

    def clear(mut self):
        self.mode = Combine.REPLACE
        self.layout = ArrangePanel()
        self.cancel()
        self.result = LassoSelection()

    def begin(mut self, point: InkSample, scale: Float64):
        var requested = self.mode
        self.cancel()
        self.mode = requested
        self.active = True
        self.origin = point
        self.scale = scale
        var r = 12/scale
        var box = self.result.bounds
        self.moving = (self.mode == Combine.REPLACE and len(self.result.slots) > 0 and box.x0-r <= point.x <= box.x1+r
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
            self.mode = Combine.REPLACE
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
            self.mode = Combine.REPLACE
            self.failed = True
            self.loop.clear()
        return False

    def advance(mut self, studio: Studio) -> Bool:
        try:
            if self.pending:
                if not self.pending.value().advance(studio, self.loop):
                    return True
                var picked = self.pending.value().take_result()
                self.pending = None
                if self.mode == Combine.REPLACE:
                    self.result = picked^
                else:
                    self.merging = SetMerge(studio,self.result,picked^,self.mode)
            elif not self.merging:
                return False
            if self.merging:
                if not self.merging.value().advance(studio,self.result):
                    return True
                self.result = self.merging.value().take_result()
            self.layout.shown = False
        except:
            self.failed = True
        self.mode = Combine.REPLACE
        self.merging = None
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
        # The outer drag frame can enclose unselected marks. Outline individual
        # members in two batches, including the white halo over dark artwork.
        var count = len(self.result.slots)
        if 2 <= count <= MAX_INDICATORS:
            var boxes = SelectionBoxes()
            if collect_boxes(studio, self.result.slots, boxes):
                for edge in range(2):
                    h.path_begin()
                    for i in range(count):
                        _brackets(boxes[i], x, y, scale, self.dx, self.dy)
                    h.path_paint(OUTLINE, 0, HALO if edge == 0 else OUTLINE, Float32(3) if edge == 0 else Float32(1.5), 1)
        if self.layout.shown and self.layout.key_mode and self.layout.key >= 0:
            var key = self.layout.key_bounds
            h.stroke_rounded_rect(x+scale*Float32(key.x0)-3,y+scale*Float32(key.y0)-3,
                                  scale*Float32(key.x1-key.x0)+6,scale*Float32(key.y1-key.y0)+6,
                                  3,3,UInt32(0xFF9C22FF))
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


comptime INVERT = 209
comptime REPLACE = 210
comptime ADD = 211
comptime SUBTRACT = 212
comptime ALL = 213
comptime CLEAR = 214


def controls(mode: Combine, has_result: Bool, scanning: Bool, matching: Bool,
             x: Float32, bottom: Float32, width: Float32, idle: Bool,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var step = (width+4)/Float32(8 if has_result else 7)
    var y = bottom-Float32(100 if has_result else 46)
    h.rect(x-8,y-6,width+16,58,12,chrome)
    h.button(stamp_ui.SHOW,x+width+4-step,y,step-4,44,"Stamps",icons.STAR if step < 68 else "",
             h.STYLE_TOOL,panel,paper,14)
    h.control_state(stamp_ui.SHOW,idle and not scanning,False)
    h.button(INVERT,x+5*step,y,step-4,44,"Invert" if step >= 54 else "Inv","",
             h.STYLE_TOOL,panel,paper,14)
    h.control_state(INVERT,idle and not scanning,False)
    if has_result:
        h.button(palette_ui.SHOW,x+6*step,y,step-4,44,"Palette" if step >= 65 else "RGB","",
                 h.STYLE_TOOL,panel,paper,14)
        h.control_state(palette_ui.SHOW,idle and not scanning,False)
    for i in range(5):
        var id = REPLACE+i
        var title = String("Replace" if step >= 72 else "Set")
        var enabled = idle and not scanning
        if id == ADD:
            title = "Add"
            enabled = enabled and has_result
        elif id == SUBTRACT:
            title = "Subtract" if step >= 72 else "Minus"
            enabled = enabled and has_result
        elif id == ALL:
            title = "Cancel" if matching else ("Select all" if step >= 78 else "All")
            enabled = enabled or matching
        elif id == CLEAR:
            title = "Cancel" if scanning else "Clear"
            enabled = (enabled and has_result) or scanning
        var active = i == mode.value
        var icon = String("")
        if step < 58:
            if id == ADD:
                icon = icons.INCREASE
            elif id == SUBTRACT:
                icon = icons.DECREASE
            elif id == CLEAR or (id == ALL and matching):
                icon = icons.CANCEL
        h.button(Int32(id),x+Float32(i)*step,y,step-4,44,title,icon,h.STYLE_TOOL,
                 accent if active else panel,chrome if active else paper,14)
        h.control_state(Int32(id),enabled,active)
