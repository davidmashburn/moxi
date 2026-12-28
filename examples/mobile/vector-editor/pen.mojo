"""Tap for a corner, drag for opposing tangents. Only Finish enters history."""
from moxi import app_host as h
from moxi_vector.bezier import BezierPath, BezierKnot, BezierKind
from moxi_vector.ink import InkSample
from moxi_vector.studio import MAX_PATH_KNOTS

comptime PEN_BACK = 136
comptime PEN_CANCEL = 137
comptime PEN_CLOSE = 138
comptime PEN_FINISH = 139
comptime PEN_FILL = 141
comptime GUIDE = UInt32(0x2059CDFF)
comptime WHITE = UInt32(0xFFFFFFFF)


def emit_path(path: BezierPath, x: Float32, y: Float32, scale: Float32):
    var first = path._knots[0]
    h.path_move(x+Float32(first.x)*scale, y+Float32(first.y)*scale)
    for i in range(path.segment_count()):
        var a = path._knots[i]
        var b = path._knots[(i+1)%path.count()]
        if a.outgoing == BezierKind.CUBIC:
            h.path_cubic(x+Float32(a.out_x)*scale, y+Float32(a.out_y)*scale,
                         x+Float32(b.in_x)*scale, y+Float32(b.in_y)*scale,
                         x+Float32(b.x)*scale, y+Float32(b.y)*scale)
        else:
            h.path_line(x+Float32(b.x)*scale,y+Float32(b.y)*scale)
    if path.closed:
        h.path_close()


def draw_path(path: BezierPath, x: Float32, y: Float32, scale: Float32,
              color: UInt32, width: Float64, filled: Bool = False):
    if path.count() < 2:
        return
    h.path_begin()
    emit_path(path, x, y, scale)
    if filled:
        h.path_paint(color,Float32(color & 255)/255,0,0,0)
    else:
        h.path_paint(0,0,color,Float32(width)*scale,Float32(color & 255)/255)


def anchors(path: BezierPath, selected: Int, x: Float32, y: Float32, scale: Float32):
    var every = max(1,(path.count()+255)//256)
    for i in range(0,path.count(),every):
        var a = path._knots[i]
        var px = x+Float32(a.x)*scale
        var py = y+Float32(a.y)*scale
        h.rect(px-5,py-5,10,10,2,GUIDE)
        h.rect(px-3,py-3,6,6,1,WHITE)
    if not 0 <= selected < path.count():
        return
    var k = path._knots[selected]
    var cx = x+Float32(k.x)*scale
    var cy = y+Float32(k.y)*scale
    for j in range(2):
        var hx = x+Float32(k.in_x if j == 0 else k.out_x)*scale
        var hy = y+Float32(k.in_y if j == 0 else k.out_y)*scale
        if hx == cx and hy == cy:
            continue
        h.line(cx,cy,hx,hy,3,WHITE)
        h.line(cx,cy,hx,hy,1.5,GUIDE)
        h.ellipse(hx-6,hy-6,12,12,WHITE)
        h.ellipse(hx-4,hy-4,8,8,GUIDE)
    h.rect(cx-7,cy-7,14,14,3,WHITE)
    h.rect(cx-5,cy-5,10,10,2,GUIDE)


def connect(mut path: BezierPath, index: Int):
    var a = path._knots[index]
    var b = path._knots[(index+1)%path.count()]
    var curved = a.x != a.out_x or a.y != a.out_y or b.x != b.in_x or b.y != b.in_y
    path._knots[index].outgoing = BezierKind.CUBIC if curved else BezierKind.LINE
    path.revision += 1


struct Pen(Movable):
    var draft: BezierPath
    var active: Bool
    var closing: Bool

    def __init__(out self):
        self.draft = BezierPath(MAX_PATH_KNOTS)
        self.active = False
        self.closing = False

    def begin(mut self, p: InkSample, scale: Float64) -> Bool:
        if self.draft.count() >= 2:
            var k = self.draft._knots[0]
            if ((k.x-p.x)**2+(k.y-p.y)**2)*scale*scale <= 14*14:
                self.closing = True
                self.active = True
                return True
        try:
            self.draft.append_knot(BezierKnot.anchor(p.x,p.y))
        except:
            return False
        self.active = True
        self.drag(p,scale)
        return True

    def drag(mut self, p: InkSample, scale: Float64):
        if not self.active or self.closing or not p.valid():
            return
        var i = self.draft.count()-1
        var k = self.draft._knots[i]
        var dx = p.x-k.x
        var dy = p.y-k.y
        if (dx*dx+dy*dy)*scale*scale < 9:
            dx = 0
            dy = 0
        k.in_x = k.x-dx
        k.in_y = k.y-dy
        k.out_x = k.x+dx
        k.out_y = k.y+dy
        if not k.valid():
            return
        self.draft._knots[i] = k
        self.draft.revision += 1
        if i > 0:
            connect(self.draft,i-1)

    def back(mut self):
        if not self.closing and self.draft.count() > 0:
            _ = self.draft._knots.pop()
            if self.draft.count():
                self.draft._knots[self.draft.count()-1].outgoing = BezierKind.LINE
            self.draft.revision += 1
        self.active = False
        self.closing = False

    def preview(self, x: Float32, y: Float32, scale: Float32, color: UInt32, width: Float64):
        draw_path(self.draft,x,y,scale,color,width)
        anchors(self.draft,self.draft.count()-1,x,y,scale)

    def controls(self, x: Float32, y: Float32, width: Float32, idle: Bool,
                 bg: UInt32, fg: UInt32, accent: UInt32, ink: UInt32):
        var step = (width+4)/5
        h.button(PEN_CANCEL,x,y,step-4,44,"Cancel","",h.STYLE_TOOL,bg,fg,14)
        h.button(PEN_BACK,x+step,y,step-4,44,"Back","",h.STYLE_TOOL,bg,fg,14)
        h.button(PEN_CLOSE,x+2*step,y,step-4,44,"Close","",h.STYLE_TOOL,bg,fg,14)
        h.button(PEN_FILL,x+3*step,y,step-4,44,"Fill","",h.STYLE_TOOL,bg,fg,14)
        h.button(PEN_FINISH,x+4*step,y,step-4,44,"Finish","",h.STYLE_TOOL,accent,ink,14)
        h.control_state(PEN_CANCEL,idle,False)
        h.control_state(PEN_BACK,idle,False)
        h.control_state(PEN_CLOSE,idle and self.draft.count() >= 2,False)
        h.control_state(PEN_FILL,idle and self.draft.count() >= 2,False)
        h.control_state(PEN_FINISH,idle and self.draft.count() >= 2,False)
