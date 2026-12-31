"""Transient blends draw in their final layer. Accept publishes the preview itself."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector import blend as bl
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


comptime SPACING = 1360
comptime CLUSTER = SPACING+1
comptime STRENGTH = CLUSTER+bl.CENTER+1
comptime COLOR = STRENGTH+1
comptime NEUTRAL = COLOR+1
comptime SPINE = NEUTRAL+1
comptime FOLLOW = SPINE+1
comptime BACKWARDS = FOLLOW+1


@fieldwise_init
struct _Pair(ImplicitlyCopyable):
    var a: Int
    var b: Int
    var guide: Int


struct BlendPanel(Movable):
    var a: Int
    var b: Int
    var steps: Int
    var limit: Int
    var reverse: Bool
    var phase: Int
    var phases: Int
    var spacing: bl.BlendSpacing
    var adjusting: Bool
    var batch: Studio
    var choices: List[_Pair]
    var index: Int
    var spine: bl.BlendSpine

    @staticmethod
    def guided(book: Studio, slots: List[Int]) raises -> Self:
        if len(slots) != 3 or not slots[0] < slots[1] < slots[2]:
            raise Error("Choose three paths")
        var choices = List[_Pair]()
        # Prefer an open spine. Keep both sources in stacking order,
        # independent of the order in which candidates are tried.
        for closed in range(2):
            for i in range(3):
                var guide = slots[i]
                if not book.can_touch(guide) or book.marks[guide].curve < 0:
                    continue
                ref path = book.curves[Int(book.marks[guide].curve)]
                if path.compound() or path.closed != Bool(closed):
                    continue
                var a = slots[1 if i == 0 else 0]
                var b = slots[1 if i == 2 else 2]
                if (bl.compatible(book,a,b) and bl.step_limit(book.curves[Int(book.marks[a].curve)],
                        book.curves[Int(book.marks[b].curve)],True) > 0):
                    # A valid stroked dot has no travel distance. Also
                    # exclude guides that exceed the measurement budget.
                    try:
                        _ = bl.BlendSpine(book,guide)
                    except:
                        continue
                    choices.append(_Pair(a,b,guide))
        if not len(choices):
            raise Error("Use two like paths and one spine")
        var first = choices[0]
        return Self(book,first.a,first.b,choices^)

    def __init__(out self, book: Studio, a: Int, b: Int, var choices: List[_Pair] = List[_Pair]()):
        self.choices = choices^
        self.index = 0
        self.spine = bl.BlendSpine()
        self.a = a
        self.b = b
        ref path = book.curves[Int(book.marks[b].curve)]
        self.limit = bl.step_limit(book.curves[Int(book.marks[a].curve)],path,len(self.choices) > 0)
        self.steps = min(self.limit,3)
        self.reverse = False
        self.phase = 0
        self.spacing = bl.BlendSpacing()
        self.adjusting = False
        self.phases = path.count() if path.closed else 1
        self.batch = Studio()
        if len(self.choices):
            self.choose(book)
        else:
            self.preview(book)

    def choose(mut self, book: Studio):
        var pair = self.choices[self.index]
        self.a = pair.a
        self.b = pair.b
        ref path = book.curves[Int(book.marks[self.b].curve)]
        self.phases = path.count() if path.closed else 1
        self.limit = bl.step_limit(book.curves[Int(book.marks[self.a].curve)],path,True)
        self.steps = min(self.steps,self.limit)
        self.phase = 0
        self.reverse = False
        try:
            var spine = bl.BlendSpine(book,pair.guide)
            spine.follow = self.spine.follow
            spine.backwards = self.spine.backwards
            self.spine = spine^
        except:
            self.spine = bl.BlendSpine()
        self.preview(book)

    def preview(mut self, book: Studio):
        if len(self.choices) and not self.spine.active():
            self.batch = Studio()
            return
        try:
            self.batch = bl.blend(book,self.a,self.b,self.steps,self.reverse,self.phase,self.spacing,self.spine)
        except:
            self.batch = Studio()

    def adjust(mut self, id: Int, x: Float32, book: Studio):
        if id == SPINE and len(self.choices) > 1:
            self.index = (self.index+1)%len(self.choices)
            self.choose(book)
            return
        if self.spine.active() and (id == FOLLOW or id == BACKWARDS):
            if id == FOLLOW:
                self.spine.follow = not self.spine.follow
            else:
                self.spine.backwards = not self.spine.backwards
            self.preview(book)
            return
        if id == SPACING:
            self.adjusting = not self.adjusting
            return
        if self.adjusting:
            if CLUSTER <= id <= CLUSTER+bl.CENTER:
                self.spacing.cluster = id-CLUSTER
            elif id == STRENGTH and self.spacing.cluster != bl.EVEN and x >= 0 and x <= 1:
                self.spacing.strength = Int(x*100+0.5)
            elif id == COLOR and x >= 0 and x <= 1:
                self.spacing.color_bias = Int(x*200+0.5)-100
            elif id == NEUTRAL:
                self.spacing.color_bias = 0
            else:
                return
        elif id == FLIP:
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
        if len(self.choices):
            if not self.spine.active():
                return String("Try a simpler spine")
            if not len(self.batch.marks):
                return String("Try another pairing or turn off Follow")
            return String("Blend · ",self.steps+2," copies", " · Loop" if self.spine.guide.closed else " · Open")
        if not len(self.batch.marks):
            return String("Try a different pairing")
        return String("Blend · ",self.steps," between")

    def spacing_controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                         panel: UInt32, paper: UInt32, accent: UInt32):
        var y = bottom-148
        h.rect(x-8,y-6,rail+16,158,12,chrome)
        var cell = (rail+4)/5
        for mode in range(bl.EVEN,bl.CENTER+1):
            var label = String("Even" if mode == bl.EVEN else "Start" if mode == bl.START
                               else "End" if mode == bl.END else "Ends" if mode == bl.ENDS else "Center")
            var chosen = self.spacing.cluster == mode
            h.button(Int32(CLUSTER+mode),x+Float32(mode)*cell,y,cell-4,44,label^,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(Int32(CLUSTER+mode),True,chosen)
        h.text(4,x,y+50,120,44,String("Strength ",self.spacing.strength,"%"),14,color=paper)
        h.slider(STRENGTH,x+120,y+50,rail-120,44,"Cluster strength",
                 Float32(self.spacing.strength)/100,accent,panel)
        h.control_state(STRENGTH,self.spacing.cluster != bl.EVEN,False)
        var bias = self.spacing.color_bias
        var label = String("Color 0%")
        if bias:
            label = String("Front " if bias > 0 else "Back ",abs(bias),"%")
        h.text(5,x,y+100,96,44,label^,14,color=paper)
        h.slider(COLOR,x+96,y+100,rail-176,44,"Color bias",Float32(bias+100)/200,accent,panel)
        h.button(NEUTRAL,x+rail-76,y+100,76,44,"Neutral","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(NEUTRAL,bias != 0,False)

    def step_controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                      panel: UInt32, paper: UInt32, accent: UInt32):
        var y = bottom-98
        if len(self.choices):
            h.rect(x-8,y-56,rail+16,158,12,chrome)
            var cell = (rail+4)/3
            h.button(SPINE,x,y-50,cell-4,44,String("Spine ",self.index+1,"/",len(self.choices)),"",h.STYLE_TOOL,panel,paper,14)
            h.control_state(SPINE,len(self.choices) > 1,False)
            var follow = self.spine.follow
            h.button(FOLLOW,x+cell,y-50,cell-4,44,"Follow","",h.STYLE_TOOL,
                     accent if follow else panel,chrome if follow else paper,14)
            h.control_state(FOLLOW,self.spine.active(),follow)
            var back = self.spine.backwards
            h.button(BACKWARDS,x+2*cell,y-50,cell-4,44,"Backwards","",h.STYLE_TOOL,
                     accent if back else panel,chrome if back else paper,14)
            h.control_state(BACKWARDS,self.spine.active(),back)
        else:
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

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        if self.adjusting:
            self.spacing_controls(x,bottom,rail,chrome,panel,paper,accent)
        else:
            self.step_controls(x,bottom,rail,chrome,panel,paper,accent)
        var step = (rail+4)/3
        h.button(CANCEL,x,bottom+8,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.button(SPACING,x+step,bottom+8,step-4,44,"Steps" if self.adjusting else "Spacing","",
                 h.STYLE_TOOL,panel,paper,14)
        h.button(APPLY,x+2*step,bottom+8,step-4,44,"Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,writable and len(self.batch.marks) > 0,False)
