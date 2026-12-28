"""Temporary lettering preview for one selected path. Keep the source intact."""
from moxi import app_host as h
from moxi_vector.bezier import BezierPath
from moxi_vector.letter_guide import LetterGuide
from moxi_vector.lettering import Baseline
import letter_tool as lt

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
    var title: String

    def __init__(out self, path: BezierPath, dx: Float64, dy: Float64) raises:
        self.guide = LetterGuide(path,dx,dy)
        self.tool = lt.LetterTool()
        self.tool.anchor = Baseline.CENTER
        self.tool.action(lt.TYPE,0)
        self.lift = 0
        self.reverse = False
        self.path = BezierPath()
        self.title = String()

    def adjust(mut self, id: Int, x: Float32):
        if self.tool.editing:
            self.tool.action(id,x)
            if self.tool.editing:
                return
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
        self.path = BezierPath()
        var size = Float64(self.tool.size)
        if not self.guide.fits(self.tool.line,size):
            self.title = "Too long · Reduce size or gap"
            return
        try:
            self.path = self.guide.place(self.tool.line,size,self.tool.anchor,self.reverse,Float64(self.lift)/100)
            self.title = "Type on path · Keep guide"
        except:
            self.title = "Sharp turn · Adjust size"

    def controls(self, left: Float32, bottom: Float32, rail: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        self.tool.controls(left,bottom+52,rail,True,panel,paper,accent,chrome,on_path=True)
        var y = bottom-100
        h.rect(left-8,y-6,rail+16,60,12,chrome)
        var step = min((rail+4)/4,Float32(100))
        var right = left+rail+4-2*step
        h.text(11,left,y,70,44,String("Lift ",self.lift),13,color=paper)
        h.slider(LIFT,left+66,y,right-left-74,44,"Baseline lift",Float32(self.lift+100)/200,accent,panel)
        h.button(FLIP,right,y,step-4,44,"Flip","",h.STYLE_TOOL,accent if self.reverse else panel,
                 chrome if self.reverse else paper,14)
        h.control_state(FLIP,True,self.reverse)
        h.button(APPLY,right+step,y,step-4,44,"Add","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,self.path.count() > 0,False)
