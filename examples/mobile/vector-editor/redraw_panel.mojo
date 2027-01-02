"""Capture one replacement in author coordinates. Nothing mutates until Apply."""
from moxi_vector.edge_effect import cycle_limit, decorate, pucker_bloat, twist
import distort_panel as dist
from moxi_vector.distort import Mapping, distort
import edge_panel as edges
from moxi import app_host as h
from moxi_vector.bezier import BezierPath
from moxi_vector.ink import InkVertex, InkSample
from moxi_vector.warp_ink import warp_ink
from moxi_vector.warp import WarpBrush, WarpMode, MAX_TWIST, MAX_RADIAL, warp
from std.math import sqrt
from moxi_vector.redraw import Redraw, Tip, TARGET_RADIUS, attach, pick_tip, extension
from moxi_vector.studio import Studio, MAX_PATH_KNOTS, measure_curve

comptime SHOW = 323
comptime CANCEL = 324
comptime OTHER = 325
comptime COMPARE = 326
comptime APPLY = 327
comptime WARP = 489
comptime RADIUS = 490
comptime STRENGTH = 491
comptime MODE = 492
comptime MODES = 4
comptime PRESSURE = 500
comptime CHOOSE_END = 589
comptime STRAIGHT = 590
comptime WARP_HEIGHT = 146


def mode_name(mode: WarpMode) -> String:
    if mode == WarpMode.PUSH:
        return "Push"
    if mode == WarpMode.TWIRL:
        return "Twirl"
    return "Pinch" if mode == WarpMode.PINCH else "Swell"


struct RedrawPanel(Movable):
    var slot: Int
    var active: Bool
    var pointer: Int
    var stylus: Bool
    var points: List[InkVertex]
    var edit: Optional[Redraw]
    var path: BezierPath
    var available: Bool
    var original: Bool
    var can_extend: Bool
    var extending: Bool
    var at_start: Bool
    var tip: Tip
    var straight: Bool
    var piece: BezierPath
    var corners: Optional[dist.DistortPanel]
    var edges: Optional[edges.EdgePanel]
    var warp_only: Bool
    var ink: Bool
    var stroke: List[InkVertex]
    var push: Bool
    var mode: WarpMode
    var radius: Int
    var pressure: Bool
    var measured: Bool
    var peak: Float64
    var strength: Int
    var title: String

    def __init__(out self, slot: Int, compound: Bool, ink: Bool = False, open_path: Bool = False):
        self.slot = slot
        self.active = False
        self.pointer = 0
        self.stylus = False
        self.points = List[InkVertex]()
        self.edit = None
        self.path = BezierPath()
        self.available = False
        self.original = False
        self.can_extend = open_path and not (compound or ink)
        self.extending = False
        self.at_start = False
        self.tip = Tip.NEAREST
        self.straight = False
        self.piece = BezierPath()
        self.corners = None
        self.edges = None
        self.warp_only = compound or ink
        self.ink = ink
        self.stroke = List[InkVertex]()
        self.push = self.warp_only
        self.mode = WarpMode.PUSH
        self.radius = 96
        self.pressure = False
        self.measured = False
        self.peak = 0
        self.strength = 100
        self.title = "Drag near the edge" if self.push else "Draw from edge to edge"

    def instruction(self) -> String:
        if self.push:
            return self.hint()
        return "Drag from a ring" if self.extending else "Draw from edge to edge"

    def preview_extension(mut self, book: Studio, scale: Float64):
        self.available = False
        self.original = False
        if len(self.points) < 2:
            self.title = self.instruction()
            return
        try:
            ref source = book.curves[Int(book.marks[self.slot].curve)]
            self.piece = extension(source,self.points,scale,book.smooth,self.tip,self.straight)
            self.path = book.extended_path(self.slot,self.piece,self.at_start)
            _ = measure_curve(self.path,book.path_paint(self.slot).width,False,0)
            self.available = True
            self.title = String("Extend · ",self.path.count()," nodes")
        except:
            self.title = "Try a different length"

    def preview(mut self, book: Studio):
        self.available = False
        self.original = False
        try:
            self.path = self.edit.value().splice()
            var style = book.path_paint(self.slot)
            _ = measure_curve(self.path,style.width,style.filled,style.outline)
            if self.path._knots == book.curves[Int(book.marks[self.slot].curve)]._knots:
                self.title = "No change · Draw again"
                return
            self.available = True
            self.title = String("Redraw · ",self.path.count()," nodes")
        except:
            self.title = "Try a shorter section"

    def hint(self) -> String:
        return "Twirl · Drag left or right" if self.mode == WarpMode.TWIRL else "Drag near the edge"

    def push_preview(mut self, book: Studio, scale: Float64):
        self.available = False
        self.original = False
        if len(self.points) < 2:
            self.title = self.hint()
            return
        var a = self.points[0]
        var b = self.points[1]
        var f = Float64(self.strength)/100
        if self.pressure and self.measured:
            if self.peak == 0:
                self.title = "Press to reshape"
                return
            f *= self.peak
        var dx = b.x-a.x
        var dy = b.y-a.y
        var r = Float64(self.radius)/scale
        var distance = abs(dx) if self.mode == WarpMode.TWIRL else sqrt(dx*dx+dy*dy)
        if distance*scale < 0.5:
            self.title = self.hint()
            return
        var amount = f*min(1.0,distance/r)
        if self.mode == WarpMode.TWIRL:
            amount *= MAX_TWIST if dx > 0 else -MAX_TWIST
        elif self.mode == WarpMode.PUSH:
            if f*distance > 4*r:
                self.title = "Increase radius or drag less"
                return
        else:
            amount *= MAX_RADIAL if self.mode == WarpMode.SWELL else -MAX_RADIAL
        try:
            var brush = WarpBrush(a.x,a.y,r,f*dx,f*dy,self.mode,amount)
            if self.ink:
                self.stroke = warp_ink(book.marks[self.slot].points,brush,scale)
                self.available = True
                self.title = String(mode_name(self.mode)," · ",len(self.stroke)," samples")
                return
            ref source = book.curves[Int(book.marks[self.slot].curve)]
            self.path = warp(source,brush,scale,MAX_PATH_KNOTS)
            var style = book.path_paint(self.slot)
            _ = measure_curve(self.path,style.width,style.filled,style.outline)
            self.available = True
            self.title = String(mode_name(self.mode)," · ",self.path.count()," nodes")
        except:
            self.title = "Try a closer or simpler edge"

    def corner_preview(mut self, book: Studio):
        self.available = False
        self.original = False
        var corners = self.corners.value()
        if corners.frame == corners.source:
            self.title = "Drag a corner"
            return
        if not corners.frame.convex():
            self.title = "Uncross the corners"
            return
        try:
            ref source = book.curves[Int(book.marks[self.slot].curve)]
            self.path = distort(source,corners.frame,corners.mode,MAX_PATH_KNOTS)
            var style = book.path_paint(self.slot)
            _ = measure_curve(self.path,style.width,style.filled,style.outline)
            if self.path._knots == source._knots:
                self.title = "Move another corner"
                return
            self.available = True
            self.title = String("Perspective" if corners.mode == Mapping.PERSPECTIVE else "Envelope",
                                " · ",self.path.count()," nodes")
        except:
            self.title = "Drag less or simplify first"

    def edge_action(mut self, id: Int, x: Float32, book: Studio):
        if self.ink or self.active or self.extending:
            return
        ref source = book.curves[Int(book.marks[self.slot].curve)]
        if id == edges.SHOW:
            self.edit = None
            self.points.clear()
            self.push = True
            self.edges = edges.EdgePanel(cycle_limit(source,MAX_PATH_KNOTS),source)
        elif not self.edges or not self.edges.value().adjust(id,x):
            return
        self.original = False
        self.available = False
        var panel = self.edges.value()
        if panel.mode != edges.TWIST and not panel.radial() and not panel.maximum:
            self.title = "Simplify the path first"
            return
        try:
            if panel.mode == edges.TWIST:
                var angle = -panel.turn if panel.reverse else panel.turn
                self.path = twist(source,angle,panel.reach,MAX_PATH_KNOTS)
            elif panel.radial():
                var amount = panel.amount if panel.mode == edges.BLOAT else -panel.amount
                self.path = pucker_bloat(source,amount,MAX_PATH_KNOTS)
            else:
                self.path = decorate(source,panel.settings,MAX_PATH_KNOTS,by_length=panel.by_length)
            var style = book.path_paint(self.slot)
            _ = measure_curve(self.path,style.width,style.filled,style.outline)
            self.title = String(edges.name(panel.mode)," · ",self.path.count()," nodes")
            self.available = True
        except:
            if panel.mode == edges.TWIST:
                self.title = "Adjust reach or simplify"
                return
            self.title = "Try a smaller amount" if panel.radial() else "Try fewer cycles or less size"

    def adjust(mut self, id: Int, x: Float32, book: Studio, scale: Float64):
        if self.active:
            return
        if id == dist.SHOW and not (self.ink or self.extending or self.edges or self.corners):
            try:
                self.corners = dist.DistortPanel(book.curves[Int(book.marks[self.slot].curve)])
                self.edit = None
                self.points.clear()
                self.push = True
                self.corner_preview(book)
            except:
                self.title = "Choose a wider or taller path"
            return
        if self.corners:
            if id == dist.BACK:
                self.corners = None
                self.push = self.warp_only
                self.original = False
                self.available = False
                self.title = self.instruction()
                return
            if id == dist.RESET:
                self.corners.value().frame = self.corners.value().source
            elif id == dist.PERSPECTIVE or id == dist.ENVELOPE:
                self.corners.value().mode = Mapping(id-dist.PERSPECTIVE)
            else:
                return
            self.corner_preview(book)
            return
        if edges.handles(id):
            self.edge_action(id,x,book)
            return
        if self.edges:
            if id == WARP:
                self.edges = None
                self.push = self.warp_only
                self.available = False
                self.original = False
                self.title = self.instruction()
            return
        if id == STRAIGHT and self.extending:
            self.straight = not self.straight
            self.preview_extension(book,scale)
        elif (id == WARP or (id == OTHER and self.can_extend and not self.push)
              or (id == CHOOSE_END and self.extending)):
            if self.warp_only:
                return
            if id == CHOOSE_END:
                self.tip = Tip((self.tip.value+1)%3)
            elif id == OTHER:
                self.extending = not self.extending
            else:
                self.extending = False
                self.push = not self.push
            self.edit = None
            self.available = False
            self.original = False
            self.points.clear()
            self.title = self.instruction()
        elif self.push and id == PRESSURE:
            self.pressure = not self.pressure
            self.push_preview(book,scale)
        elif self.push and MODE <= id < MODE+MODES:
            self.mode = WarpMode(id-MODE)
            self.push_preview(book,scale)
        elif self.push and x >= 0 and x <= 1:
            if id == RADIUS:
                self.radius = 12+Int(244*x+0.5)
            elif id == STRENGTH:
                self.strength = 1+Int(99*x+0.5)
            self.push_preview(book,scale)

    def sample(mut self, book: Studio, p: InkSample, scale: Float64, id: Int,
               stylus: Bool, begin: Bool, end: Bool, cancel: Bool, measured: Bool):
        var delta = book.offset(self.slot)
        var v = InkVertex(p.x-delta.x,p.y-delta.y,1)
        var row = Int(book.marks[self.slot].curve)
        if self.corners:
            if begin:
                if (not self.active and not self.original and not cancel and p.valid()
                        and self.corners.value().begin(v,scale)):
                    self.active = True
                    self.pointer = id
                    self.stylus = stylus
                return
            if not self.active or self.stylus != stylus or self.pointer != id:
                return
            var changed = self.corners.value().move(v,cancel)
            if cancel or end:
                self.active = False
                self.corners.value().grip = -1
            if changed:
                self.corner_preview(book)
            return
        if begin:
            if self.active and (not stylus or self.stylus):
                return
            self.active = False
            self.points.clear()
            if self.extending:
                self.available = False
                self.original = False
                try:
                    self.at_start = pick_tip(book.curves[row],v,scale,self.tip) == 0
                except:
                    self.title = self.instruction()
                    return
            elif not self.push:
                try:
                    _ = attach(book.curves[row],v,scale)
                except:
                    self.title = "Start on the path"
                    return
            self.measured = False
            self.peak = 0
            self.pointer = id
            self.stylus = stylus
            self.active = True
            self.original = False
            self.available = False
            self.edit = None
            self.title = "Lift to preview" if self.extending else "Finish on the path"
        if not self.active or self.stylus != stylus or self.pointer != id:
            return
        if cancel or not p.valid():
            self.active = False
            self.available = False
            self.points.clear()
            self.title = self.instruction()
            return
        if self.push:
            if begin:
                self.points.append(v)
                self.points.append(v)
            # Use actual contact only. Releasing the pen must not relax
            # a deformation. A new drag starts at the original strength.
            if stylus and measured and not end:
                self.measured = True
                self.peak = max(self.peak,min(p.pressure,1.0))
            self.points[1] = v
            self.push_preview(book,scale)
            if end:
                self.active = False
            return
        var n = len(self.points)
        if not n or self.points[n-1].x != v.x or self.points[n-1].y != v.y:
            if n >= MAX_PATH_KNOTS:
                self.active = False
                self.points.clear()
                self.title = "Try a shorter section"
                return
            self.points.append(v)
        if end:
            self.active = False
            if self.extending:
                self.preview_extension(book,scale)
                return
            try:
                self.edit = Redraw(book.curves[row],self.points,scale,book.smooth)
                self.preview(book)
            except:
                self.title = "Draw between two edges"

    def overlay(self, book: Studio, x: Float32, y: Float32, scale: Float32):
        if self.corners:
            if not self.original:
                self.corners.value().overlay(x,y,scale)
            return
        if self.edges:
            return
        var ax = Float32(0)
        var ay = Float32(0)
        if self.extending and not self.available:
            ref source = book.curves[Int(book.marks[self.slot].curve)]
            for i in range(2):
                if ((self.active and self.at_start != (i == 0)) or
                        (self.tip != Tip.NEAREST and self.tip.value != i+1)):
                    continue
                var k = source._knots[0 if not i else source.count()-1]
                ax = x+scale*Float32(k.x)
                ay = y+scale*Float32(k.y)
                var r = Float32(TARGET_RADIUS)
                h.stroke_ellipse(ax-r,ay-r,2*r,2*r,4,0xFFFFFFFF)
                h.stroke_ellipse(ax-r,ay-r,2*r,2*r,2,0x2059CDFF)
                h.ellipse(ax-3,ay-3,6,6,0x2059CDFF)
        if self.push and len(self.points) == 2 and not self.original:
            var a = self.points[0]
            var b = self.points[1]
            var px = x+scale*Float32(a.x)
            var py = y+scale*Float32(a.y)
            var r = Float32(self.radius)
            for i in range(2):
                var color = UInt32(0xFFFFFFDD if not i else 0x2059CDFF)
                var weight = Float32(3 if not i else 1)
                h.stroke_ellipse(px-r,py-r,2*r,2*r,weight,color)
                h.line(px,py,x+scale*Float32(b.x),y+scale*Float32(b.y),weight,color)
            return
        if not self.active or not len(self.points):
            return
        h.path_begin()
        for i in range(len(self.points)):
            var px = x+scale*Float32(self.points[i].x)
            var py = y+scale*Float32(self.points[i].y)
            if not i:
                h.path_move(ax if self.extending else px,ay if self.extending else py)
            elif not self.extending or not self.straight or i == len(self.points)-1:
                h.path_line(px,py)
        h.path_paint(0,0,0x2059CDFF,2,1)

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        var y = bottom+8
        var step = (rail+4)/4
        var action = (rail+4)/Float32(3 if self.ink else 4)
        h.button(CANCEL,x,y,action-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        if self.push and not self.corners:
            h.rect(x-8,bottom-WARP_HEIGHT-6,rail+16,WARP_HEIGHT+10,12,chrome)
        if self.corners:
            self.corners.value().controls(x,bottom,rail,chrome,panel,paper,accent)
        elif self.edges:
            self.edges.value().controls(x,bottom,rail,chrome,panel,paper,accent)
            h.button(WARP,x+step,y,step-4,44,"Back","",h.STYLE_TOOL,panel,paper,14)
        elif self.push:
            for i in range(MODES):
                var selected = self.mode == WarpMode(i)
                h.button(Int32(MODE+i),x+Float32(i)*step,bottom-WARP_HEIGHT,step-4,44,mode_name(WarpMode(i)),"",
                         h.STYLE_TOOL,accent if selected else panel,chrome if selected else paper,14)
                h.control_state(Int32(MODE+i),not self.active,selected)
            h.text(5,x,bottom-96,110,44,String("Radius ",self.radius),14,color=paper)
            h.slider(RADIUS,x+110,bottom-96,rail-110,44,"Warp radius",Float32(self.radius-12)/244,accent,panel)
            h.text(6,x,bottom-48,90,44,String("Force ",self.strength,"%"),14,color=paper)
            h.slider(STRENGTH,x+90,bottom-48,rail-184,44,"Warp strength",Float32(self.strength-1)/99,accent,panel)
            h.button(PRESSURE,x+rail-88,bottom-48,88,44,"Pressure","",h.STYLE_TOOL,
                     accent if self.pressure else panel,chrome if self.pressure else paper,14)
            h.control_state(PRESSURE,not self.active,self.pressure)
            if not self.warp_only:
                h.button(WARP,x+step,y,step-4,44,"Redraw","",h.STYLE_TOOL,panel,paper,14)
            elif not self.ink:
                h.button(edges.SHOW,x+step,y,step-4,44,"Edges","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(edges.SHOW,not self.active,False)
        else:
            h.rect(x-8,bottom-54,rail+16,58,12,chrome)
            var unit = (rail+4)/3
            h.button(WARP,x,bottom-48,unit-4,44,"Warp","",h.STYLE_TOOL,panel,paper,14)
            if not self.extending:
                h.button(edges.SHOW,x+unit,bottom-48,unit-4,44,"Edges","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(edges.SHOW,not self.active,False)
                h.button(dist.SHOW,x+2*unit,bottom-48,unit-4,44,"Distort","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(dist.SHOW,not self.active,False)
            if self.extending:
                var which = String("Nearest" if self.tip == Tip.NEAREST else "Start" if self.tip == Tip.START else "End")
                h.button(CHOOSE_END,x+unit,bottom-48,unit-4,44,which,"",h.STYLE_TOOL,panel,paper,14)
                h.control_state(CHOOSE_END,not self.active,False)
                h.button(STRAIGHT,x+2*unit,bottom-48,unit-4,44,"Straight","",h.STYLE_TOOL,
                         accent if self.straight else panel,chrome if self.straight else paper,14)
                h.control_state(STRAIGHT,not self.active,self.straight)
            if self.can_extend:
                h.button(OTHER,x+step,y,step-4,44,"Extend","",h.STYLE_TOOL,
                         accent if self.extending else panel,chrome if self.extending else paper,14)
                h.control_state(OTHER,not self.active,self.extending)
            else:
                h.button(OTHER,x+step,y,step-4,44,"Other side" if step >= 90 else "Other","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(OTHER,Bool(self.edit) and self.edit.value().source.closed,False)
        if not self.warp_only and not self.corners:
            h.control_state(WARP,not self.active,False)
        h.button(COMPARE,x+rail+4-2*action,y,action-4,44,"Preview" if self.original else "Original","",
                 h.STYLE_TOOL,panel,paper,14)
        h.control_state(COMPARE,self.available and not self.active,False)
        h.button(APPLY,x+rail+4-action,y,action-4,44,"Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,writable and self.available and not self.original and not self.active,False)
