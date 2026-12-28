"""Transient blends draw in their final layer. Accept publishes the preview itself."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.blend import blend, MAX_STEPS, MAX_BLEND_KNOTS
from moxi_vector.studio import Studio
from pen import draw_path

comptime SHOW = 297
comptime LESS = 298
comptime MORE = 299
comptime FLIP = 300
comptime BEFORE = 301
comptime AFTER = 302
comptime CANCEL = 303
comptime APPLY = 304
comptime SLIDER = 305


struct BlendPanel(Movable):
    var a: Int
    var b: Int
    var steps: Int
    var limit: Int
    var reverse: Bool
    var phase: Int
    var phases: Int
    var batch: Studio

    def __init__(out self, book: Studio, a: Int, b: Int):
        self.a = a
        self.b = b
        ref path = book.curves[Int(book.marks[b].curve)]
        self.limit = min(MAX_STEPS,MAX_BLEND_KNOTS//path.count())
        self.steps = min(self.limit,3)
        self.reverse = False
        self.phase = 0
        self.phases = path.count() if path.closed else 1
        self.batch = Studio()
        self.preview(book)

    def preview(mut self, book: Studio):
        try:
            self.batch = blend(book,self.a,self.b,self.steps,self.reverse,self.phase)
        except:
            self.batch = Studio()

    def adjust(mut self, id: Int, x: Float32, book: Studio):
        if id == FLIP:
            self.reverse = not self.reverse
            # Keep the same first anchor when reversing a closed path.
            if self.phases > 1:
                self.phase = self.phases-1-self.phase
        elif id == LESS or id == MORE:
            self.steps = max(1,min(self.limit,self.steps+(1 if id == MORE else -1)))
        elif id == SLIDER and x >= 0 and x <= 1:
            var steps = 1+Int(x*Float32(self.limit-1)+0.5)
            if steps == self.steps:
                return
            self.steps = steps
        elif id == BEFORE or id == AFTER:
            self.phase = (self.phase+self.phases+(1 if id == AFTER else -1))%self.phases
        else:
            return
        self.preview(book)

    def draw(self, x: Float32, y: Float32, scale: Float32):
        for i in range(len(self.batch.marks)):
            var style = self.batch.path_paint(i)
            draw_path(self.batch.curves[i],x,y,scale,style.color,style.width,style.filled,style.outline)

    def title(self) -> String:
        if not len(self.batch.marks):
            return String("Try a different pairing")
        return String("Blend · ",self.steps," between")

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        var y = bottom-98
        h.rect(x-8,y-6,rail+16,108,12,chrome)
        h.button(LESS,x,y,44,44,"Fewer steps",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
        h.control_state(LESS,self.steps > 1,False)
        h.button(MORE,x+rail-44,y,44,44,"More steps",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
        h.control_state(MORE,self.steps < self.limit,False)
        h.text(4,x+48,y,48,44,String(self.steps),14,align=h.ALIGN_CENTER,color=paper)
        h.slider(SLIDER,x+100,y,rail-152,44,"Blend steps",
                 Float32(self.steps-1)/Float32(max(1,self.limit-1)),accent,panel)
        h.control_state(SLIDER,self.limit > 1,False)
        var step = (rail+4)/3
        h.button(FLIP,x,y+50,step-4,44,"Reverse","",h.STYLE_TOOL,
                 accent if self.reverse else panel,chrome if self.reverse else paper,14)
        h.control_state(FLIP,True,self.reverse)
        h.button(BEFORE,x+step,y+50,step-4,44,"Previous","",h.STYLE_TOOL,panel,paper,14)
        h.button(AFTER,x+2*step,y+50,step-4,44,"Next","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(BEFORE,self.phases > 1,False)
        h.control_state(AFTER,self.phases > 1,False)
        h.button(CANCEL,x,bottom+8,rail/2-2,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.button(APPLY,x+rail/2+2,bottom+8,rail/2-2,44,"Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,writable and len(self.batch.marks) > 0,False)
