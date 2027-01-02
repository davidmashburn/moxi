"""Point editing for the selected channel of a Curves preview."""
from std.math import isfinite
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi.pixel_histogram import PixelHistogram
from moxi.pixel_curves import PixelCurves, ToneCurve, MAX_POINTS
import moxi.pixel_levels as levels
import level_tools


comptime PREVIOUS = 994
comptime NEXT = PREVIOUS+1
comptime ADD = NEXT+1
comptime DELETE = ADD+1
comptime SMOOTH = DELETE+1
comptime INPUT = SMOOTH+1
comptime OUTPUT = INPUT+1
comptime CORNER = 1564
comptime _RADIUS = 18
comptime _PAD = 14


def _marker(x: Float32, y: Float32, radius: Float32, corner: Bool, color: UInt32):
    if not corner:
        h.ellipse(x-radius,y-radius,2*radius,2*radius,color)
        return
    var r = radius+1
    h.path_begin()
    h.path_move(x-r,y)
    h.path_line(x,y-r)
    h.path_line(x+r,y)
    h.path_line(x,y+r)
    h.path_close()
    h.path_paint_rgba(color)


@fieldwise_init
struct Graph(ImplicitlyCopyable, Equatable):
    var left: Float32
    var top: Float32
    var width: Float32
    var height: Float32

    def x(self, input: Int) -> Float32:
        return self.left+self.width*Float32(input)/255

    def y(self, output: Float64) -> Float32:
        return self.top+self.height*(1-Float32(output)/255)

    def pick(self, curve: ToneCurve, x: Float32, y: Float32) -> Int:
        var best = Float32(_RADIUS*_RADIUS)
        var index = -1
        for i in range(len(curve)):
            var dx = x-self.x(curve.x(i))
            var dy = y-self.y(Float64(curve.y(i)))
            if dx*dx+dy*dy <= best:
                best = dx*dx+dy*dy
                index = i
        return index

    def draw(self, curve: ToneCurve, selected: Int, histogram: PixelHistogram,
             channel: Int, panel: UInt32, paper: UInt32, accent: UInt32):
        h.rect(self.left-_PAD,self.top-_PAD,self.width+2*_PAD,self.height+2*_PAD,10,panel)
        level_tools.distribution(histogram,channel,self.left,self.top,self.width,self.height,
                                 (accent & 0xFFFFFF00) | 128)
        var grid = (paper & 0xFFFFFF00) | 48
        for i in range(5):
            var u = self.left+self.width*Float32(i)/4
            var v = self.top+self.height*Float32(i)/4
            h.line(u,self.top,u,self.top+self.height,1,grid)
            h.line(self.left,v,self.left+self.width,v,1,grid)
        h.line(self.left,self.top+self.height,self.left+self.width,self.top,1,grid)
        h.path_begin()
        h.path_move(self.left,self.y(Float64(curve.y(0))))
        for i in range(1,256):
            h.path_line(self.x(i),self.y(curve.map(Float64(i))))
        h.path_paint_rgba(0,paper,2)
        for i in range(len(curve)):
            var u = self.x(curve.x(i))
            var v = self.y(Float64(curve.y(i)))
            _marker(u,v,5,curve.corner(i),paper)
            _marker(u,v,3,curve.corner(i),panel)
        var u = self.x(curve.x(selected))
        var v = self.y(Float64(curve.y(selected)))
        _marker(u,v,8,curve.corner(selected),accent)
        _marker(u,v,4,curve.corner(selected),panel)


def _gap(curve: ToneCurve) -> Int:
    var width = 1
    var x = -1
    for i in range(1,len(curve)):
        var d = curve.x(i)-curve.x(i-1)
        if d > width:
            x = curve.x(i-1)+(d+1)//2
            width = d
    return x


struct CurvePanel(ImplicitlyCopyable):
    var spec: PixelCurves
    var channel: Int
    var selected: Int
    var graph: Graph
    var dragging: Bool
    var _pen: Bool
    var _pointer: Int
    var _saved: ToneCurve
    var _prior: Int
    var _dx: Float32
    var _dy: Float32

    def __init__(out self):
        self.spec = PixelCurves()
        self.channel = levels.RGB
        self.selected = 0
        self.graph = Graph(0,0,0,0)
        self.dragging = False
        self._pen = False
        self._pointer = 0
        self._saved = ToneCurve()
        self._prior = 0
        self._dx = 0
        self._dy = 0

    def change(mut self, id: Int32, value: Float32) -> Bool:
        if self.dragging:
            return False
        var curve = self.spec[self.channel]
        var byte = Int(h.clamp(value,0,1)*255+0.5)
        if level_tools.CHANNEL <= Int(id) < level_tools.RESET:
            self.channel = Int(id)-level_tools.CHANNEL
            self.selected = 0
            return False
        elif id == level_tools.RESET:
            curve = ToneCurve()
            self.selected = 0
        elif id == ADD:
            if len(curve) == MAX_POINTS:
                return False
            var x = _gap(curve)
            self.selected = curve.add(x,Int(curve.map(Float64(x))+0.5))
        elif id == DELETE:
            if not curve.remove(self.selected):
                return False
            self.selected -= 1
        elif id == PREVIOUS or id == NEXT:
            self.selected = max(0,min(len(curve)-1,self.selected+(1 if id == NEXT else -1)))
            return False
        elif id == SMOOTH:
            curve.smooth = not curve.smooth
        elif id == CORNER:
            if not curve.smooth or not curve.toggle_corner(self.selected):
                return False
        elif id == INPUT or id == OUTPUT:
            if not curve.drag(self.selected,byte if id == INPUT else curve.x(self.selected),
                              byte if id == OUTPUT else curve.y(self.selected)):
                return False
        else:
            return False
        self.spec[self.channel] = curve
        return True

    def cancel(mut self):
        if self.dragging:
            self.spec[self.channel] = self._saved
            self.selected = self._prior
            self.dragging = False

    def point(mut self, id: Int, x: Float32, y: Float32, pen: Bool,
              begin: Bool, end: Bool, cancel: Bool) -> Bool:
        """Move the guide while dragging. Schedule a fresh tile pass on release."""
        var g = self.graph
        var valid = isfinite(x) and isfinite(y)
        if begin:
            if (cancel or not valid or g.width <= 0 or g.height <= 0
                    or not g.left-_PAD <= x <= g.left+g.width+_PAD
                    or not g.top-_PAD <= y <= g.top+g.height+_PAD):
                return False
            if self.dragging:
                if self._pen or not pen:
                    return False
                self.cancel()
            var curve = self.spec[self.channel]
            self._saved = curve
            self._prior = self.selected
            var i = g.pick(curve,x,y)
            if i < 0:
                var u = Int(h.clamp((x-g.left)/g.width,0,1)*255+0.5)
                var v = Int(h.clamp(1-(y-g.top)/g.height,0,1)*255+0.5)
                i = curve.add(u,v)
                if i < 0:
                    return False
                self.spec[self.channel] = curve
            self.selected = i
            self._dx = g.x(curve.x(i))-x
            self._dy = g.y(Float64(curve.y(i)))-y
            self._pointer = id
            self._pen = pen
            self.dragging = True
        if not self.dragging or self._pointer != id or self._pen != pen:
            return False
        if cancel or not valid:
            self.cancel()
            return False
        var curve = self.spec[self.channel]
        var u = Int(h.clamp((x+self._dx-g.left)/g.width,0,1)*255+0.5)
        var v = Int(h.clamp(1-(y+self._dy-g.top)/g.height,0,1)*255+0.5)
        _ = curve.drag(self.selected,u,v)
        self.spec[self.channel] = curve
        if not end:
            return False
        self.dragging = False
        return (len(curve) != len(self._saved) or curve.x(self.selected) != self._saved.x(self.selected)
                or curve.y(self.selected) != self._saved.y(self.selected))

    def controls(mut self, histogram: PixelHistogram, idle: Bool, left: Float32, bottom: Float32, rail: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var wide = rail >= 460
        var top = bottom-Float32(194 if wide else 294)
        var w = min(rail*0.38,rail-292) if wide else rail-116
        var y = top+Float32(0 if wide else 50)
        var graph = Graph(left+_PAD,y+_PAD,w-2*_PAD,Float32(194 if wide else 144)-2*_PAD)
        if graph != self.graph:
            self.cancel()
            self.graph = graph
        var enabled = idle and not self.dragging
        var curve = self.spec[self.channel]
        var middle = 0 < self.selected < len(curve)-1
        h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
        graph.draw(curve,self.selected,histogram,self.channel,panel,paper,accent)
        var right = left+w+8
        var space = rail-w-8
        var start = right if wide else left
        var span = ((space if wide else rail)+4)/Float32(levels.CHANNELS+1)
        for i in range(levels.CHANNELS+1):
            var id = Int32(level_tools.CHANNEL+i)
            var active = i == self.channel
            h.button(id,start+Float32(i)*span,top,span-4,44,"Reset" if id == level_tools.RESET else level_tools.name(i),
                     "",h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
            h.control_state(id,enabled,active)
        var cell = (space+4)/Float32(6 if wide else 2)
        for i in range(6):
            var id = Int32(level_tools.PICK if i == 5 else PREVIOUS+i)
            var x = right+cell*Float32(i if wide else i%2)
            var row = top+50+Float32(0 if wide else i//2)*50
            var label = String("Prev" if id == PREVIOUS else "Next" if id == NEXT else
                               "Add point" if id == ADD else "Delete point" if id == DELETE else
                               "Pick" if id == level_tools.PICK else "Smooth")
            var icon = String(icons.INSERT if id == ADD else icons.DELETE if id == DELETE else "")
            var active = id == SMOOTH and curve.smooth
            var allow = (self.selected > 0 if id == PREVIOUS else self.selected+1 < len(curve) if id == NEXT
                         else len(curve) < MAX_POINTS if id == ADD else middle if id == DELETE else True)
            h.button(id,x,row,cell-4,44,label,icon,h.STYLE_TOOL,accent if active else panel,
                     chrome if active else paper,13)
            h.control_state(id,enabled and allow,active)
        for i in range(2):
            var id = Int32(INPUT+i)
            var row = bottom-94+50*Float32(i)
            var label = String("Output" if i else "Input")
            var value = curve.y(self.selected) if i else curve.x(self.selected)
            h.text(Int32(5+i),start+4,row,90,44,String(label," ",value),14,color=paper)
            var width = left+rail-start-98
            if i == 0:
                var corner = curve.corner(self.selected)
                h.button(CORNER,left+rail-64,row,64,44,"Corner","",h.STYLE_TOOL,
                         accent if corner else panel,chrome if corner else paper,13)
                h.control_state(CORNER,enabled and middle and curve.smooth,corner)
                width -= 72
            h.slider(id,start+98,row,width,44,String("Curve ", "output" if i else "input"),
                     Float32(value)/255,accent,panel)
            h.control_state(id,enabled and (middle or i == 1),False)
