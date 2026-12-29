"""Drag the four corners of a local path box with pen, touch or mouse."""
from moxi import app_host as h
from moxi_vector.bezier import BezierPath, bezier_geometry_bounds
from moxi_vector.distort import Frame, Corner, Mapping
from moxi_vector.ink import InkVertex

comptime SHOW = 748
comptime PERSPECTIVE = 749
comptime ENVELOPE = 750
comptime RESET = 751
comptime BACK = 752
comptime RADIUS = 22


struct DistortPanel(ImplicitlyCopyable):
    var source: Frame
    var frame: Frame
    var mode: Mapping
    var grip: Int
    var before: Corner
    var start: Corner

    def __init__(out self, path: BezierPath) raises:
        var box = bezier_geometry_bounds(path)
        self.source = Frame.rectangle(box)
        if box.x1-box.x0 <= 1e-6 or box.y1-box.y0 <= 1e-6 or not self.source.convex():
            raise Error("Choose a path with width and height")
        self.frame = self.source
        self.mode = Mapping.PERSPECTIVE
        self.grip = -1
        self.before = self.frame.a
        self.start = self.frame.a

    def begin(mut self, p: InkVertex, scale: Float64) -> Bool:
        self.grip = -1
        var best = Float64(RADIUS*RADIUS)/(scale*scale)
        for i in range(4):
            var a = self.frame.point(i)
            var d = (p.x-a.x)*(p.x-a.x)+(p.y-a.y)*(p.y-a.y)
            if d <= best:
                self.grip = i
                self.before = a
                best = d
        self.start = Corner(p.x,p.y)
        return self.grip >= 0

    def move(mut self, p: InkVertex, cancel: Bool) -> Bool:
        var q = self.before
        if not cancel:
            q = Corner(q.x+(p.x-self.start.x),q.y+(p.y-self.start.y))
        if not q.valid() or q == self.frame.point(self.grip):
            return False
        self.frame.place(self.grip,q)
        return True

    def overlay(self, x: Float32, y: Float32, scale: Float32):
        var color = UInt32(0x2059CDFF if self.frame.convex() else 0xC63729FF)
        for i in range(4):
            var p = self.frame.point(i)
            var q = self.frame.point((i+1)%4)
            var ax = x+scale*Float32(p.x)
            var ay = y+scale*Float32(p.y)
            var bx = x+scale*Float32(q.x)
            var by = y+scale*Float32(q.y)
            h.line(ax,ay,bx,by,3,0xFFFFFFCC)
            h.line(ax,ay,bx,by,1,color)
        for i in range(4):
            var p = self.frame.point(i)
            var px = x+scale*Float32(p.x)
            var py = y+scale*Float32(p.y)
            var radius = Float32(10 if self.grip == i else 8)
            h.ellipse(px-radius,py-radius,2*radius,2*radius,0xFFFFFFFF)
            h.stroke_ellipse(px-radius,py-radius,2*radius,2*radius,2,color)
            h.ellipse(px-3,py-3,6,6,color)

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32):
        var step = (rail+4)/3
        var active = self.grip >= 0
        h.rect(x-8,bottom-54,rail+16,58,12,chrome)
        for i in range(2):
            var selected = self.mode == Mapping(i)
            h.button(Int32(PERSPECTIVE+i),x+Float32(i)*step,bottom-48,step-4,44,
                     "Envelope" if i else "Perspective","",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,13)
            h.control_state(Int32(PERSPECTIVE+i),not active,selected)
        h.button(RESET,x+2*step,bottom-48,step-4,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(RESET,not active and self.frame != self.source,False)
        h.button(BACK,x+(rail+4)/4,bottom+8,(rail+4)/4-4,44,"Back","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(BACK,not active,False)
