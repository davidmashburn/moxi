"""Compare the fitted path and its source before spending a history entry."""
from moxi import app_host as h
from moxi_vector.reduce import simplify_ink, selected_ink
from moxi_vector.simplify import Simplifier, NodeBrush
from moxi_vector.ink import InkVertex, InkSample
from moxi_vector.studio import Studio, measure_curve

comptime SHOW = 264
comptime FINE = 265
comptime MEDIUM = 266
comptime BOLD = 267
comptime COMPARE = 268
comptime CANCEL = 269
comptime APPLY = 270
comptime BRUSH = 496
comptime RADIUS = 497
comptime CLEAR = 498
comptime BRUSH_HEIGHT = 104


struct SimplifyPanel(Movable):
    var slot: Int
    var choice: Int
    var scale: Float64
    var original: Bool
    var available: Bool
    var local: Bool
    var active: Bool
    var pointer: Int
    var stylus: Bool
    var radius: Int
    var last: InkVertex
    var region: NodeBrush
    var stroke: NodeBrush
    var fit: Optional[Simplifier]
    var mask: List[UInt8]
    var kept: List[InkVertex]
    var count: Int

    def __init__(out self, book: Studio, slot: Int, choice: Int, scale: Float64) raises:
        self.slot = slot
        self.choice = choice
        self.scale = scale
        self.original = False
        self.available = False
        self.local = False
        self.active = False
        self.pointer = 0
        self.stylus = False
        self.radius = 24
        self.last = InkVertex(0,0,0)
        self.region = NodeBrush(0)
        self.stroke = NodeBrush(0)
        self.mask = List[UInt8]()
        self.kept = List[InkVertex]()
        self.count = len(book.marks[slot].points)
        self.fit = None
        self.refit(book)

    def pending(self) -> Bool:
        return self.fit and not self.fit.value().done

    def refit(mut self, book: Studio) raises:
        self.available = False
        self.original = False
        var points = Float64(0.25 if self.choice == FINE else (1.0 if self.choice == MEDIUM else 3.0))
        if self.count:
            ref stroke = book.marks[self.slot].points
            self.mask = simplify_ink(stroke,points/self.scale,self.region.selected)
            self.kept = selected_ink(stroke,self.mask)
            self.available = len(self.kept) < self.count
            return
        ref source = book.curves[Int(book.marks[self.slot].curve)]
        self.fit = Simplifier(source,points/self.scale,self.region.selected)
        if self.local and not self.region.count:
            self.fit.value().done = True

    def adjust(mut self, book: Studio, id: Int, x: Float32) raises:
        if self.active:
            return
        if id == RADIUS and self.local:
            if x >= 0 and x <= 1:
                self.radius = 8+Int(88*x+0.5)
            return
        if id == BRUSH or (id == CLEAR and self.local):
            var size = self.count if self.count else self.fit.value().original
            self.local = id == CLEAR or not self.local
            self.region = NodeBrush(size if self.local else 0)
        elif FINE <= id <= BOLD:
            self.choice = id
        else:
            return
        self.refit(book)

    def sample(mut self, book: Studio, p: InkSample, id: Int, stylus: Bool, begin: Bool,
               end: Bool, cancel: Bool) raises -> Bool:
        if not self.local:
            return False
        var delta = book.offset(self.slot)
        var v = InkVertex(p.x-delta.x,p.y-delta.y,0)
        if begin:
            if self.active and (not stylus or self.stylus):
                return False
            self.stroke.selected = self.region.selected.copy()
            self.stroke.count = self.region.count
            self.last = v
            self.pointer = id
            self.stylus = stylus
            self.active = True
        if not self.active or self.stylus != stylus or self.pointer != id:
            return False
        if cancel or not p.valid():
            self.active = False
            return False
        ref mark = book.marks[self.slot]
        var radius = Float64(self.radius)/self.scale
        if self.count:
            self.stroke.sweep(mark.points,self.last,v,radius)
        else:
            self.stroke.sweep(book.curves[Int(mark.curve)],self.last,v,radius)
        self.last = v
        if not end:
            return False
        self.active = False
        if self.stroke.count == self.region.count:
            return False
        swap(self.stroke,self.region)
        self.refit(book)
        return True

    def overlay(self, book: Studio, x: Float32, y: Float32, scale: Float32):
        if not self.local or not self.active:
            return
        ref mark = book.marks[self.slot]
        if self.stroke.count:
            # Bound host commands on dense art. The fit still sees every node.
            var stride = (self.stroke.count+511)//512
            var skip = 0
            h.path_begin()
            for i in range(1,len(self.stroke.selected)-1):
                if self.stroke.selected[i]:
                    if skip:
                        skip -= 1
                        continue
                    skip = stride-1
                    if self.count:
                        ref p = mark.points[i]
                        h.path_disc(x+scale*Float32(p.x),y+scale*Float32(p.y),3)
                    else:
                        ref k = book.curves[Int(mark.curve)]._knots[i]
                        h.path_disc(x+scale*Float32(k.x),y+scale*Float32(k.y),3)
            h.path_paint_rgba(0x2059CDFF,0xFFFFFFFF,1)
        var r = Float32(self.radius)
        var px = x+scale*Float32(self.last.x)-r
        var py = y+scale*Float32(self.last.y)-r
        h.stroke_ellipse(px,py,2*r,2*r,3,0xFFFFFFFF)
        h.stroke_ellipse(px,py,2*r,2*r,1,0x2059CDFF)

    def advance(mut self, book: Studio) raises -> Bool:
        if not self.fit.value().advance():
            return False
        if self.fit.value().path.count() < self.fit.value().original:
            var style = book.path_paint(self.slot)
            _ = measure_curve(self.fit.value().path,style.width,style.filled,style.outline)
            self.available = True
        return True

    def title(self) -> String:
        if self.count:
            if self.active:
                return String(self.stroke.count," brushed samples")
            if self.local and not self.region.count:
                return String("Brush over samples")
            if not self.available:
                return String("Keep all ",self.count," samples")
            return String(self.count," → ",len(self.kept)," samples")
        if self.active:
            return String(self.stroke.count," brushed nodes")
        if self.local and not self.region.count:
            return String("Brush over nodes")
        if not self.fit.value().done:
            return String("Simplifying…")
        if not self.available:
            return String("Keep all ",self.fit.value().original," nodes")
        return String(self.fit.value().original," → ",self.fit.value().path.count()," nodes")

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        var y = bottom-46
        if self.local:
            h.rect(x-8,bottom-BRUSH_HEIGHT,rail+16,BRUSH_HEIGHT+4,12,chrome)
            h.text(5,x,bottom-96,90,44,String("Radius ",self.radius),14,color=paper)
            h.slider(RADIUS,x+90,bottom-96,rail-166,44,"Simplify radius",Float32(self.radius-8)/88,accent,panel)
            h.button(CLEAR,x+rail-70,bottom-96,70,44,"Clear","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(CLEAR,not self.active and self.region.count > 0,False)
        else:
            h.rect(x-8,y-6,rail+16,56,12,chrome)
        var step = (rail+4)/3
        for i in range(3):
            var id = FINE+i
            var chosen = self.choice == id
            var title = String("Fine · ¼ pt") if id == FINE else String("Soft · 1 pt" if id == MEDIUM else "Bold · 3 pt")
            h.button(Int32(id),x+Float32(i)*step,y,step-4,44,title,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(Int32(id),not self.active,chosen)
        y = bottom+8
        step = (rail+4)/4
        h.button(CANCEL,x,y,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        var all = String("All" if self.count else "All nodes")
        h.button(BRUSH,x+step,y,step-4,44,all if self.local else String("Brush"),"",h.STYLE_TOOL,panel,paper,14)
        h.control_state(BRUSH,not self.active,False)
        h.button(COMPARE,x+rail+4-2*step,y,step-4,44,"Preview" if self.original else "Original","",
                 h.STYLE_TOOL,panel,paper,14)
        h.control_state(COMPARE,self.available and not self.active,False)
        h.button(APPLY,x+rail+4-step,y,step-4,44,"Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,writable and self.available and not self.original and not self.active,False)
