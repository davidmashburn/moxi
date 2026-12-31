"""Drag one perspective corner, keeping the previous preview until release."""
from std.math import floor
from moxi import app_host as h
from moxi.pixel_warp import WarpCorners, WarpPoint, PixelWarp
from moxi_vector.ink import InkSample
from moxi_vector.studio import PixelOrigin


comptime WARP = 1270
comptime CORNER = WARP+1
comptime RESET_FRAME = CORNER+4
comptime PANEL_HEIGHT = 152
comptime _HIT = 22


struct WarpHandles(ImplicitlyCopyable):
    var frame: WarpCorners
    var selected: Int
    var dragging: Bool
    var rejected: Bool
    var _anchor: InkSample
    var _pen: Bool
    var _trial: WarpCorners

    def __init__(out self, width: Int, height: Int):
        self.frame = WarpCorners.rectangle(width,height)
        self.selected = 0
        self.dragging = False
        self.rejected = False
        self._anchor = InkSample(0,0,0)
        self._pen = False
        self._trial = self.frame

    def change(mut self, id: Int32, width: Int, height: Int) -> Bool:
        if CORNER <= Int(id) < CORNER+4:
            self.selected = Int(id)-CORNER
            self.rejected = False
        elif id == RESET_FRAME:
            var changed = self.frame != WarpCorners.rectangle(width,height)
            self = Self(width,height)
            return changed
        return False

    def _pick(mut self, sample: InkSample, scale: Float64, origin: PixelOrigin):
        # Drag from elsewhere on the canvas to reach a covered or offscreen
        # corner. A direct grab inside a handle takes precedence.
        var nearest = (Float64(_HIT)/scale)*(Float64(_HIT)/scale)
        for i in range(4):
            var p = self.frame.corner(i)
            var dx = sample.x-Float64(origin.x+p.x)
            var dy = sample.y-Float64(origin.y+p.y)
            var distance = dx*dx+dy*dy
            if distance < nearest:
                self.selected = i
                nearest = distance

    def drag(mut self, point: InkSample, scale: Float64, origin: PixelOrigin, width: Int, height: Int,
             pen: Bool, begin: Bool, end: Bool, cancel: Bool) -> Bool:
        if begin:
            if cancel or not point.valid() or not scale > 0 or (self.dragging and (self._pen or not pen)):
                return False
            self._pick(point,scale,origin)
            self._anchor = point
            self._pen = pen
            self.dragging = True
            self.rejected = False
        if not self.dragging or self._pen != pen or point.id != self._anchor.id:
            return False
        if cancel or not point.valid():
            self.dragging = False
            return False
        var p = self.frame.corner(self.selected)
        p.x += Int(floor(point.x-self._anchor.x+0.5))
        p.y += Int(floor(point.y-self._anchor.y+0.5))
        self._trial = self.frame
        if self.selected == 0:
            self._trial.a = p
        elif self.selected == 1:
            self._trial.b = p
        elif self.selected == 2:
            self._trial.c = p
        else:
            self._trial.d = p
        if not end:
            return False
        self.dragging = False
        if self._trial == self.frame:
            return False
        try:
            var shape = PixelWarp(width,height,self._trial)
            self.rejected = not PixelOrigin(origin.x+shape.dx,origin.y+shape.dy).valid()
        except:
            self.rejected = True
        if self.rejected:
            return False
        self.frame = self._trial
        return True

    def overlay(self, x: Float32, y: Float32, scale: Float32, light: UInt32, dark: UInt32, accent: UInt32):
        var frame = self._trial if self.dragging else self.frame
        for i in range(4):
            var a = frame.corner(i)
            var b = frame.corner((i+1)%4)
            var ax = x+Float32(a.x)*scale
            var ay = y+Float32(a.y)*scale
            var bx = x+Float32(b.x)*scale
            var by = y+Float32(b.y)*scale
            h.line(ax,ay,bx,by,3,dark)
            h.line(ax,ay,bx,by,1,light)
        for i in range(4):
            var corner = frame.corner(i)
            var u = x+Float32(corner.x)*scale
            var v = y+Float32(corner.y)*scale
            var active = i == self.selected
            var r = Float32(10 if active else 7)
            h.ellipse(u-r,v-r,r*2,r*2,dark)
            h.ellipse(u-r+2,v-r+2,r*2-4,r*2-4,accent if active else light)

    def controls(self, left: Float32, top: Float32, rail: Float32, panel: UInt32, paper: UInt32,
                 accent: UInt32, chrome: UInt32):
        var cell = (rail+4)/4
        for i in range(4):
            var id = Int32(CORNER+i)
            var selected = self.selected == i
            var label = "Top left" if i == 0 else "Top right" if i == 1 else "Lower right" if i == 2 else "Lower left"
            h.button(id,left+Float32(i)*cell,top,cell-4,44,label,"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,not self.dragging,selected)
        var frame = self._trial if self.dragging else self.frame
        var p = frame.corner(self.selected)
        var hint = String("X ",p.x,"   Y ",p.y) if self.dragging else String("Drag corner or canvas")
        if self.rejected:
            hint = "Try a smaller move"
        h.text(2,left,top+50,rail-99,44,hint,14,color=paper)
        h.button(RESET_FRAME,left+rail-96,top+50,96,44,"Reset corners","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(RESET_FRAME,not self.dragging,False)
