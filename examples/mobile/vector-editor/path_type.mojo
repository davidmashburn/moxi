"""Temporary lettering preview for one selected path. Keep the source intact."""
from moxi import app_host as h
from moxi_vector.bezier import BezierPath
from moxi_vector.letter_guide import LetterGuide
from moxi_vector.lettering import Baseline
import letter_tool as lt

comptime SLIDE = 737
comptime UPRIGHT = 738
comptime FIT = 739
comptime INSET = 156
comptime SHOW = 453
comptime LIFT = 454
comptime FLIP = 455
comptime APPLY = 456


struct PathType(Movable):
    var guide: LetterGuide
    var tool: lt.LetterTool
    var lift: Int
    var reverse: Bool
    var path: BezierPath
    var position: Optional[Float64]
    var upright: Bool
    var dragging: Bool
    var pointer: Int
    var stylus: Bool
    var prior: Optional[Float64]
    var title: String

    def __init__(out self, path: BezierPath, dx: Float64, dy: Float64) raises:
        self.guide = LetterGuide(path,dx,dy)
        self.tool = lt.LetterTool()
        self.tool.anchor = Baseline.CENTER
        self.tool.action(lt.TYPE,0)
        self.lift = 0
        self.reverse = False
        self.path = BezierPath()
        self.position = None
        self.upright = False
        self.dragging = False
        self.pointer = 0
        self.stylus = False
        self.prior = None
        self.title = String()

    def midpoint(self) -> Float64:
        return self.guide.midpoint(self.tool.line,Float64(self.tool.size),self.tool.anchor,self.position)

    def fraction(self) -> Float64:
        if self.position:
            return self.position.value()
        if self.guide.measure.closed:
            return max(0.0,min(1.0,self.midpoint()/self.guide.length))
        return Float64(self.tool.anchor.value)/2

    def point(mut self, id: Int, stylus: Bool, x: Float64, y: Float64, scale: Float64,
              begin: Bool, end: Bool, cancel: Bool):
        if self.tool.editing or not self.guide.fits(self.tool.line,Float64(self.tool.size)):
            return
        if self.dragging:
            if self.pointer != id or self.stylus != stylus or begin:
                return
            if cancel:
                self.position = self.prior
                self.dragging = False
                self.rebuild()
                return
        elif not begin or cancel:
            return
        try:
            var p = self.guide.measure.nearest(x,y)
            if begin:
                if ((p.x-x)**2+(p.y-y)**2)*scale*scale > 22*22:
                    return
                self.dragging = True
                self.prior = self.position
                self.pointer = id
                self.stylus = stylus
            self.position = self.guide.position(self.tool.line,Float64(self.tool.size),p.distance,self.reverse)
            self.dragging = not end
        except:
            if not self.dragging:
                return
            self.position = self.prior
            self.dragging = False
        self.rebuild()

    def overlay(self, x: Float32, y: Float32, zoom: Float32):
        if self.tool.editing or not self.guide.fits(self.tool.line,Float64(self.tool.size)):
            return
        var d = self.midpoint()
        var p = self.guide.measure.at(self.guide.length-d if self.reverse else d)
        var cx = x+Float32(p.x)*zoom
        var cy = y+Float32(p.y)*zoom
        h.stroke_ellipse(cx-8,cy-8,16,16,5,0xFFFFFFFF)
        h.stroke_ellipse(cx-8,cy-8,16,16,2,0x225DD8FF)
        if self.dragging:
            h.ellipse(cx-4,cy-4,8,8,0x225DD8FF)

    def adjust(mut self, id: Int, x: Float32):
        if self.tool.editing:
            self.tool.action(id,x)
            if self.tool.editing:
                return
        elif id == SLIDE and Float32(0) <= x <= 1:
            self.position = Float64(x)
        elif id == UPRIGHT:
            self.upright = not self.upright
        elif id == FIT:
            var size = self.guide.fit_size(self.tool.line,lt.MIN_SIZE,lt.MAX_SIZE)
            if size:
                self.tool.size = size
        elif id == FLIP:
            self.reverse = not self.reverse
        elif id == LIFT and x >= 0 and x <= 1:
            self.lift = Int(200*x+0.5)-100
            if abs(self.lift) < 4:
                self.lift = 0
        else:
            self.tool.action(id,x)
            if self.tool.editing:
                return
            if lt.ALIGN <= id <= lt.LAST:
                self.position = None
        self.rebuild()

    def rebuild(mut self):
        self.path = BezierPath()
        var size = Float64(self.tool.size)
        if not self.guide.fits(self.tool.line,size):
            self.title = "Too long · Reduce size or gap"
            return
        try:
            self.path = self.guide.place(self.tool.line,size,self.tool.anchor,self.reverse,Float64(self.lift)/100,
                                         self.position,self.upright)
            self.title = "Drag along the guide"
        except:
            self.title = "Sharp turn · Adjust size"

    def controls(self, left: Float32, bottom: Float32, rail: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        self.tool.controls(left,bottom+52,rail,not self.dragging,panel,paper,accent,chrome,
                           on_path=True,sliding=Bool(self.position))
        var y = bottom-100
        h.rect(left-8,y-56,rail+16,110,12,chrome)
        var step = min((rail+4)/4,Float32(100))
        var right = left+rail+4-2*step
        var ready = not self.dragging
        var size = self.guide.fit_size(self.tool.line,lt.MIN_SIZE,lt.MAX_SIZE)
        var slide = Float32(self.fraction())
        h.text(12,left,y-50,68,44,String("At ",Int(slide*100+0.5),"%"),13,color=paper)
        h.slider(SLIDE,left+66,y-50,right-left-74,44,"Type position",slide,accent,panel)
        h.control_state(SLIDE,ready and self.tool.size <= size,False)
        h.button(UPRIGHT,right,y-50,step-4,44,"Upright","",h.STYLE_TOOL,accent if self.upright else panel,
                 chrome if self.upright else paper,13)
        h.control_state(UPRIGHT,ready,self.upright)
        h.button(FIT,right+step,y-50,step-4,44,"Fit","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(FIT,ready and size > 0 and size != self.tool.size,False)
        h.text(11,left,y,70,44,String("Lift ",self.lift),13,color=paper)
        h.slider(LIFT,left+66,y,right-left-74,44,"Baseline lift",Float32(self.lift+100)/200,accent,panel)
        h.control_state(LIFT,ready,False)
        h.button(FLIP,right,y,step-4,44,"Flip","",h.STYLE_TOOL,accent if self.reverse else panel,
                 chrome if self.reverse else paper,14)
        h.control_state(FLIP,ready,self.reverse)
        h.button(APPLY,right+step,y,step-4,44,"Add","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,ready and self.path.count() > 0,False)
