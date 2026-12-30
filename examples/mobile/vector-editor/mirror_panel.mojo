"""Position a reflection line independently of the rotation and repeat pivots."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.affine import Affine
from moxi_vector.visibility import InkBounds

comptime SHOW = 709
comptime LEFT = 710
comptime RIGHT = 711
comptime TOP = 712
comptime BOTTOM = 713
comptime HORIZONTAL = 714
comptime DOWN = 715
comptime VERTICAL = 716
comptime UP = 717
comptime ANGLE = 718
comptime LESS = 719
comptime MORE = 720
comptime SELECTION = 721
comptime PAGE = 722


@fieldwise_init
struct Axis(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var angle: Int

    def matrix(self) raises -> Affine:
        return Affine.reflection(self.x,self.y,Float64(self.angle))

    def action(mut self, id: Int, value: Float32, box: InkBounds,
               page_x: Float64, page_y: Float64):
        if LEFT <= id <= BOTTOM or id == SELECTION:
            self.x = (box.x0+box.x1)/2
            self.y = (box.y0+box.y1)/2
            if id == LEFT or id == RIGHT:
                self.x = box.x0 if id == LEFT else box.x1
                self.angle = 90
            elif id == TOP or id == BOTTOM:
                self.y = box.y0 if id == TOP else box.y1
                self.angle = 0
        elif id == PAGE:
            self.x = page_x
            self.y = page_y
        elif HORIZONTAL <= id <= UP:
            self.angle = 45*(id-HORIZONTAL)
        elif id == ANGLE and value >= 0 and value <= 1:
            self.angle = Int(value*180+0.5)
        elif id == LESS or id == MORE:
            self.angle = max(0,min(180,self.angle+(-1 if id == LESS else 1)))

    def guide(self, left: Float32, top: Float32, zoom: Float32, length: Float32):
        try:
            var t = self.matrix()
            # I + reflection projects onto the axis at twice scale. Choose
            # the longer column so the line always crosses the entire page.
            var u = t.vector(1,0)
            var dx = Float32(1+u.x if u.x >= 0 else u.y)*length
            var dy = Float32(u.y if u.x >= 0 else 1-u.x)*length
            var cx = left+zoom*Float32(self.x)
            var cy = top+zoom*Float32(self.y)
            h.line(cx-dx,cy-dy,cx+dx,cy+dy,1,0x2059CDBB)
        except:
            return

    def controls(self, x: Float32, bottom: Float32, rail: Float32, side: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var cell = (rail+4)/4
        for i in range(4):
            var left = x+Float32(i)*cell
            var edge = "Left" if i == 0 else ("Right" if i == 1 else ("Top" if i == 2 else "Bottom"))
            h.button(Int32(LEFT+i),left,bottom-142,cell-4,44,edge,"",h.STYLE_TOOL,panel,paper,14)
            var active = self.angle%180 == 45*i
            h.button(Int32(HORIZONTAL+i),left,bottom-92,cell-4,44,String(i*45,"°"),"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,15)
            h.control_state(Int32(HORIZONTAL+i),True,active)
        var right = x+rail
        h.text(10,x+2,bottom-42,76,44,String("Axis ",self.angle,"°"),14,weight=h.WEIGHT_BOLD,color=paper)
        h.slider(ANGLE,x+79,bottom-42,rail-182,44,"Mirror axis in degrees",Float32(self.angle)/180,accent,panel)
        h.button(LESS,right-92,bottom-42,44,44,"Decrease angle",icons.DECREASE,h.STYLE_TOOL,panel,paper,16)
        h.control_state(LESS,self.angle>0,False)
        h.button(MORE,right-44,bottom-42,44,44,"Increase angle",icons.INCREASE,h.STYLE_TOOL,panel,paper,16)
        h.control_state(MORE,self.angle<180,False)
        var step = side+4
        h.button(SELECTION,x+step,bottom+8,side,44,"Center","",h.STYLE_TOOL,panel,paper,14)
        h.button(PAGE,x+2*step,bottom+8,side,44,"Page","",h.STYLE_TOOL,panel,paper,14)
