"""Gesture-local region selection. Only Keep and Copy publish artwork."""
from moxi import app_host as h
from moxi_vector.bezier import BezierPath
from moxi_vector.faces import Faces
from moxi_vector.ink import InkVertex, InkSample
from moxi_vector.studio import Studio
from pen import draw_path

comptime ADD = 366
comptime REMOVE = 367
comptime CLEAR = 368
comptime CANCEL = 369
comptime COPY = 370
comptime KEEP = 371


def _ring(ring: List[InkVertex], left: Float32, top: Float32, scale: Float32):
    h.path_move(left+scale*Float32(ring[0].x),top+scale*Float32(ring[0].y))
    for j in range(1,len(ring)):
        h.path_line(left+scale*Float32(ring[j].x),top+scale*Float32(ring[j].y))
    h.path_close()


struct Builder(Movable):
    var upper: Int
    var lower: Int
    var dx: Float64
    var dy: Float64
    var graph: Faces
    var lines: Bool
    var mask: UInt64
    var backup: UInt64
    var removing: Bool
    var active: Bool
    var stylus: Bool
    var pointer: Int
    var previous: InkVertex
    var path: BezierPath
    var refused: Bool

    def __init__(out self, book: Studio, upper: Int, lower: Int, scale: Float64) raises:
        var graph = book.regions(upper,lower,scale)
        var d = book.offset(upper)
        self.lines = book.needs_linearization(upper,lower) and not graph.retains_curves()
        self.graph = graph^
        self.upper = upper
        self.lower = lower
        self.dx = d.x
        self.dy = d.y
        self.mask = 0
        self.backup = 0
        self.removing = False
        self.active = False
        self.stylus = False
        self.pointer = 0
        self.previous = InkVertex(0,0,0)
        self.path = BezierPath()
        self.refused = False

    def title(self) -> String:
        if self.refused:
            return String("Unable to save shape")
        if not self.active and self.mask != 0 and not self.path.count():
            return String("Avoid point-only contacts")
        var prefix = "To lines · " if self.lines else ("Curves · " if self.graph.retains_curves() else "")
        if self.active or not self.mask:
            return String(prefix,"Sweep to ", "remove" if self.removing else "add")
        return String(prefix,"Front paint · ",self.path.count()," nodes")

    def sample(mut self, p: InkSample, stylus: Bool, begin: Bool, end: Bool, cancel: Bool):
        var v = InkVertex(p.x-self.dx,p.y-self.dy,0)
        if begin:
            if self.active or not p.valid():
                return
            self.active = True
            self.stylus = stylus
            self.pointer = p.id
            self.backup = self.mask
            self.previous = v
            self.refused = False
        if not self.active or self.stylus != stylus or self.pointer != p.id:
            return
        if cancel or not p.valid():
            self.mask = self.backup
            self.active = False
            return
        self.mask = self.graph.sweep(self.mask,self.previous,v,self.removing)
        self.previous = v
        if end:
            self.active = False
            if self.mask == self.backup:
                return
            self.path = BezierPath()
            if self.mask:
                try:
                    self.path = self.graph.merge(self.mask)
                except:
                    pass

    def overlay(self, x: Float32, y: Float32, scale: Float32):
        var left = x+Float32(self.dx)*scale
        var top = y+Float32(self.dy)*scale
        for i in range(len(self.graph.loops)):
            ref ring = self.graph.loops[i]
            var selected = (self.mask & Faces.bit(i)) != 0
            h.path_begin()
            _ring(ring,left,top,scale)
            for hole in self.graph.holes[i]:
                _ring(hole,left,top,scale)
            h.path_paint_rgba(UInt32(0x85EDDBB0 if selected else 0),0x192F68BB,1)
        if not self.active and self.path.count():
            draw_path(self.path,left,top,scale,0xFFFFFFFF,4/Float64(scale))
            draw_path(self.path,left,top,scale,0x2656BCFF,2/Float64(scale))

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        var y = bottom-46
        var step = (rail+4)/3
        h.rect(x-8,y-6,rail+16,112,12,chrome)
        for i in range(6):
            var id = ADD+i
            var selected = (id == ADD and not self.removing) or (id == REMOVE and self.removing)
            var label = String("Add")
            if id == REMOVE:
                label = "Remove"
            elif id == CLEAR:
                label = "Clear"
            elif id == CANCEL:
                label = "Cancel"
            elif id == COPY:
                label = "Copy"
            elif id == KEEP:
                label = "Keep only"
            var enabled = not self.active
            if id == KEEP or id == COPY:
                enabled = enabled and writable and self.path.count() > 0
            if id == CLEAR:
                enabled = enabled and self.mask != 0
            var lit = selected or id == KEEP
            h.button(Int32(id),x+Float32(i%3)*step,y+Float32(i//3)*50,step-4,44,label,"",
                     h.STYLE_TOOL,accent if lit else panel,chrome if lit else paper,14)
            h.control_state(Int32(id),enabled,selected)
