"""Tap a bounded cell to set or clear a pending fill."""
from moxi import app_host as h
from moxi_vector.ink import InkSample
from moxi_vector.studio import Studio
from bucket import Bucket

comptime SHOW = 513
comptime FIRST = 514
comptime CUSTOM = 519
comptime REMOVE = 520
comptime RESET = 521
comptime CANCEL = 522
comptime APPLY = 523


comptime GAPS = 524
comptime GAPS_END = GAPS+4
comptime HEIGHT = 102


def gap(index: Int) -> Int:
    return 0 if index == 0 else (2 if index == 1 else (6 if index == 2 else 12))


struct BucketPanel(Movable):
    var distance: Int
    var tool: Bucket
    var color: UInt32
    var custom: UInt32
    var active: Bool
    var stylus: Bool
    var pointer: Int
    var title: String

    def __init__(out self, book: Studio, slots: List[Int], scale: Float64) raises:
        self.distance = 0
        self.tool = Bucket(book,slots,scale)
        self.color = book.color
        self.custom = book.color
        self.active = False
        self.stylus = False
        self.pointer = 0
        self.title = ""
        self.refresh()

    def refresh(mut self):
        var n = len(self.tool.batch.marks)
        if not len(self.tool.colors):
            self.title = "No areas · Try gaps"
        elif not self.color:
            self.title = "Tap to remove fill"
        elif not n:
            if self.distance:
                self.title = String("Links · ",len(self.tool.graph.bridges),"   Areas · ",len(self.tool.colors))
            else:
                self.title = String("Tap to fill · ",len(self.tool.colors)," area" if len(self.tool.colors)==1 else " areas")
        else:
            self.title = String("Bucket · ",n," / 8")

    def sample(mut self, p: InkSample, stylus: Bool, begin: Bool, end: Bool, cancel: Bool):
        if begin and (not self.active or (stylus and not self.stylus)):
            self.active = True
            self.stylus = stylus
            self.pointer = p.id
        if not self.active or self.stylus != stylus or self.pointer != p.id:
            return
        if cancel or not p.valid():
            self.active = False
        elif end:
            self.active = False
            try:
                if self.tool.paint(p.x,p.y,self.color):
                    self.refresh()
                else:
                    self.title = "Tap inside an area"
            except error:
                self.title = String(error)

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
        var y = bottom-44
        h.rect(x-8,y-58,rail+16,158,12,chrome)
        var step = (rail+4)/4
        for i in range(4):
            var value = gap(i)
            var chosen = value == self.distance
            var label = String("Gaps off") if not i else String("Gap ",value)
            h.button(Int32(GAPS+i),x+step*Float32(i),y-52,step-4,44,label,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(Int32(GAPS+i),not self.active and not len(self.tool.batch.marks),chosen)
        step = (rail+4)/6
        h.button(CUSTOM,x+step*5,y,step-4,44,"Bucket color","",h.STYLE_COLOR_WELL,self.custom,paper,0)
        h.control_state(CUSTOM,not self.active,self.color == self.custom)
        step = (rail+4)/4
        y += 52
        var any = len(self.tool.batch.marks) > 0
        h.button(CANCEL,x,y,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.button(REMOVE,x+step,y,step-4,44,"Remove","",h.STYLE_TOOL,
                 panel if self.color else accent,paper if self.color else chrome,14)
        h.control_state(REMOVE,not self.active,not self.color)
        h.button(RESET,x+step*2,y,step-4,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(RESET,not self.active and any,False)
        h.button(APPLY,x+step*3,y,step-4,44,"Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,not self.active and any and writable,False)
