"""Tap or sweep across bounded cells to set or clear pending fills."""
from moxi import app_host as h
from moxi_vector.ink import InkSample, InkVertex
from moxi_vector.cell_sweep import sweep_cells
from moxi_vector.studio import Studio
import swatches as sw
from bucket import Bucket, FillPreview

comptime SHOW = 513
comptime FIRST = 514
comptime CUSTOM = 519
comptime REMOVE = 520
comptime RESET = 521
comptime CANCEL = 522
comptime APPLY = 523


comptime SAME = 806
comptime GAPS = 524
comptime GAPS_END = GAPS+4
comptime HEIGHT = 102


def gap(index: Int) -> Int:
    return 0 if index == 0 else (2 if index == 1 else (6 if index == 2 else 12))


struct BucketPanel(Movable):
    var split_cache: Bool
    var distance: Int
    var tool: Bucket
    var color: UInt32
    var custom: UInt32
    var library: Optional[sw.Swatches]
    var same: Bool
    var removing: Bool
    var active: Bool
    var stylus: Bool
    var pointer: Int
    var origin: InkVertex
    var waiting: UInt64
    var ambiguous: Bool
    var previous: InkVertex
    var sweeping: Bool
    var visited: UInt64
    var prior: Optional[FillPreview]
    var title: String

    def __init__(out self, book: Studio, slots: List[Int], scale: Float64) raises:
        self.split_cache = False
        self.distance = 0
        self.tool = Bucket(book,slots,scale)
        self.color = book.color
        self.custom = book.color
        self.library = None
        self.same = False
        self.removing = False
        self.active = False
        self.stylus = False
        self.pointer = 0
        self.origin = InkVertex(0,0,0)
        self.waiting = 0
        self.ambiguous = False
        self.previous = InkVertex(0,0,0)
        self.sweeping = False
        self.visited = 0
        self.prior = None
        self.title = ""
        self.refresh()

    def choose(mut self, color: UInt32):
        self.removing = False
        self.color = color
        self.refresh()

    def swatch_action(mut self, id: Int):
        if id == sw.BACK or id == CANCEL:
            self.library = None
        else:
            var picked = self.library.value().action(id,self.color)
            if picked:
                self.library = None
                self.choose(picked.value())
                return
        self.refresh()

    def refresh(mut self):
        var n = len(self.tool.batch.marks)
        if self.library:
            self.title = self.library.value().message.copy()
        elif not len(self.tool.colors):
            self.title = "No areas · Try gaps"
        elif self.same:
            self.title = "Clear matching fills" if self.removing else "Replace matching fills"
        elif self.removing:
            self.title = "Tap or sweep to clear"
        elif not n:
            if self.distance:
                self.title = String("Links · ",len(self.tool.graph.bridges),"   Areas · ",len(self.tool.colors))
            else:
                self.title = String("Tap or sweep · ",len(self.tool.colors)," area" if len(self.tool.colors)==1 else " areas")
        else:
            self.title = String("Bucket · ",n," / 8")

    def restore(mut self) -> Bool:
        self.active = False
        if not self.prior:
            return False
        var old = self.prior.take()
        swap(self.tool.colors,old.colors)
        swap(self.tool.batch,old.batch)
        self.refresh()
        return True

    def sample(mut self, p: InkSample, stylus: Bool, begin: Bool, end: Bool, cancel: Bool) -> Bool:
        if self.library:
            return False
        var color = UInt32(0) if self.removing else self.color
        var dirty = False
        var point = InkVertex(p.x,p.y,0)
        if begin:
            if self.active:
                if not stylus or self.stylus:
                    return False
                dirty = self.restore()
            self.active = True
            self.stylus = stylus
            self.pointer = p.id
            self.origin = point
            self.waiting = 0
            self.ambiguous = False
            self.previous = point
            self.sweeping = False
            self.visited = 0
        if not self.active or self.stylus != stylus or self.pointer != p.id:
            return False
        if cancel or not p.valid():
            return self.restore() or dirty
        var dx = (p.x-self.origin.x)*self.tool.zoom
        var dy = (p.y-self.origin.y)*self.tool.zoom
        self.sweeping = self.sweeping or dx*dx+dy*dy > 16
        # Track the actual polyline within tap tolerance. Only commit its
        # crossings (or refuse an ambiguous one) once a sweep starts.
        if self.sweeping or not end:
            try:
                self.waiting |= sweep_cells(self.tool.graph,self.tool.fit,self.previous,point)
            except:
                self.ambiguous = True
            self.previous = point
        try:
            if self.sweeping:
                if self.ambiguous:
                    raise Error("Try a clearer crossing")
                var hits = self.waiting & ~self.visited
                self.waiting = 0
                if hits:
                    self.visited |= hits
                    if self.tool.stage(hits,color,self.prior,self.same):
                        dirty = True
                    self.refresh()
            elif end:
                if self.tool.paint(p.x,p.y,color,self.same):
                    self.refresh()
                    dirty = True
                else:
                    self.title = "Tap inside an area"
            if end:
                if self.sweeping and not self.visited:
                    self.title = "Sweep inside an area"
                self.active = False
                self.prior = None
        except error:
            dirty = self.restore() or dirty
            self.title = String(error)
        return dirty

    def overlay(self, x: Float32, y: Float32, scale: Float32):
        for link in self.tool.graph.bridges:
            var a = x+scale*Float32(link.a.x)
            var b = y+scale*Float32(link.a.y)
            var c = x+scale*Float32(link.b.x)
            var d = y+scale*Float32(link.b.y)
            h.line(a,b,c,d,8,0xFFFFFFFF)
            h.line(a,b,c,d,4,0xDE216EFF)
            h.ellipse((a+c)/2-3,(b+d)/2-3,6,6,0xDE216EFF)

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        if self.library:
            self.library.value().controls(self.color,x,bottom,rail,chrome,panel,paper,accent)
            return
        var y = bottom-44
        h.rect(x-8,y-58,rail+16,158,12,chrome)
        var step = (rail+4)/5
        var compact = step < 80
        var font = Float32(12 if compact else 14)
        for i in range(4):
            var value = gap(i)
            var chosen = value == self.distance
            var label = String("Gaps off") if not i else String("Gap ",value)
            h.button(Int32(GAPS+i),x+step*Float32(i),y-52,step-4,44,label,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,font)
            h.control_state(Int32(GAPS+i),not self.active and not len(self.tool.batch.marks),chosen)
        # Keep the current paint visible even if it came from a saved slot
        # and is different from all six wells.
        var rgb = self.color | 255
        var light = 299*(rgb >> 24)+587*((rgb >> 16) & 255)+114*((rgb >> 8) & 255) >= 145000
        h.button(sw.SHOW,x+step*4,y-52,step-4,44,"Colors" if compact else "Swatches","",
                 h.STYLE_TOOL,rgb,chrome if light else paper,font)
        h.control_state(sw.SHOW,not self.active,False)
        var well = (rail+4)/6
        h.button(CUSTOM,x+well*5,y,well-4,44,"Bucket color","",h.STYLE_COLOR_WELL,self.custom,paper,0)
        h.control_state(CUSTOM,not self.active,not self.removing and self.color == self.custom)
        y += 52
        var any = len(self.tool.batch.marks) > 0
        h.button(CANCEL,x,y,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,font)
        h.button(REMOVE,x+step,y,step-4,44,"Remove","",h.STYLE_TOOL,
                 accent if self.removing else panel,chrome if self.removing else paper,font)
        h.control_state(REMOVE,not self.active,self.removing)
        h.button(SAME,x+step*2,y,step-4,44,"Same","",h.STYLE_TOOL,
                 accent if self.same else panel,chrome if self.same else paper,font)
        h.control_state(SAME,not self.active,self.same)
        h.button(RESET,x+step*3,y,step-4,44,"Reset","",h.STYLE_TOOL,panel,paper,font)
        h.control_state(RESET,not self.active and any,False)
        h.button(APPLY,x+step*4,y,step-4,44,"Apply","",h.STYLE_TOOL,accent,chrome,font)
        h.control_state(APPLY,not self.active and any and writable,False)
