"""Two independently adjustable markers on one pressure stroke."""
from moxi import app_host as h
from moxi_vector.ink import InkVertex
from moxi_vector.trim import Span, Pieces, ink_at, project_ink, trim_ink

comptime SHOW = 352
comptime A = 353
comptime B = 354
comptime START = 355
comptime END = 356
comptime ERASE = 357
comptime KEEP = 358


struct TrimPanel(Movable):
    var a: Float64
    var b: Float64
    var second: Bool
    var keep: Bool
    var pieces: Optional[Pieces]
    var point_a: InkVertex
    var point_b: InkVertex

    def __init__(out self):
        self.a = -1
        self.b = -1
        self.second = False
        self.keep = False
        self.pieces = None
        self.point_a = InkVertex(0,0,0)
        self.point_b = InkVertex(0,0,0)

    def span(self) -> Span:
        return Span(min(self.a,self.b),max(self.a,self.b),self.keep)

    def title(self) -> String:
        if self.a >= 0 and self.b >= 0 and not self.pieces:
            return String("Pick a distinct span")
        return String("Tap stroke for B" if self.second else "Tap stroke for A")

    def locate(mut self, u: Float64, source: List[InkVertex]):
        if u < 0:
            return
        if self.second:
            self.b = u
            self.point_b = ink_at(source,u)
        else:
            self.a = u
            self.point_a = ink_at(source,u)
        self.second = not self.second
        self.refresh(source)

    def refresh(mut self, source: List[InkVertex]):
        self.pieces = None
        if self.a >= 0 and self.b >= 0:
            try:
                self.pieces = trim_ink(source,self.span())
            except:
                pass

    def pick(mut self, x: Float64, y: Float64, scale: Float64, source: List[InkVertex]):
        self.locate(project_ink(source,x,y,scale),source)

    def action(mut self, id: Int, source: List[InkVertex]):
        if id == A or id == B:
            self.second = id == B
        elif id == START or id == END:
            self.locate(0 if id == START else Float64(len(source)-1),source)
        elif id == ERASE or id == KEEP:
            self.keep = id == KEEP
            self.refresh(source)

    def overlay(self, x: Float32, y: Float32, scale: Float32):
        for i in range(2):
            if (self.a if i == 0 else self.b) < 0:
                continue
            var p = self.point_a if i == 0 else self.point_b
            var cx = x+scale*Float32(p.x)
            var cy = y+scale*Float32(p.y)
            var active = (i == 1) == self.second
            var color = UInt32(0x225DD8FF if active else 0x502564FF)
            h.stroke_ellipse(cx-8,cy-8,16,16,5,0xFFFFFFFF)
            h.stroke_ellipse(cx-8,cy-8,16,16,2,color)
            h.rect(cx-10,cy-34,20,20,5,color)
            h.text(Int32(22+i),cx-10,cy-34,20,20,"A" if i == 0 else "B",14,align=h.ALIGN_CENTER,color=0xFFFFFFFF)

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool, cancel: Int, apply_id: Int):
        var step = (rail+4)/4
        var y = bottom-46
        h.rect(x-8,y-6,rail+16,112,12,chrome)
        for j in range(2):
            var active = self.second == (j == 1)
            var key = Int32(A+j)
            h.button(key,x+step*Float32(j),y,step-4,44,"Point A" if j == 0 else "Point B","",
                     h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
            h.control_state(key,True,active)
            active = self.keep == (j == 1)
            key = Int32(ERASE+j)
            var label = String("Erase span" if j == 0 else "Keep span")
            if step < 94:
                label = "Erase" if j == 0 else "Keep"
            h.button(key,x+step*Float32(j+1),bottom+8,step-4,44,label,"",
                     h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
            h.control_state(key,True,active)
        h.button(START,x+2*step,y,step-4,44,"Start","",h.STYLE_TOOL,panel,paper,14)
        h.button(END,x+3*step,y,step-4,44,"End","",h.STYLE_TOOL,panel,paper,14)
        h.button(Int32(cancel),x,bottom+8,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.button(Int32(apply_id),x+3*step,bottom+8,step-4,44,"Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(Int32(apply_id),writable and Bool(self.pieces),False)
