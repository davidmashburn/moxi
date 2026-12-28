"""Scrub an outline in place, with one measured guide for the whole preview."""
from moxi import app_host as h
from moxi_vector.dashes import DashGuide, DashPattern
from moxi_vector.bezier import BezierPath

comptime SHOW = 467
comptime DOTS = 468
comptime FIT = 469
comptime LENGTH = 470
comptime GAP = 471
comptime PHASE = 472


comptime PAIRS = 564
comptime ADD = 565
comptime REMOVE = 566
comptime SELECT = 567
comptime MAX_PAIRS = 3


@fieldwise_init
struct Pair(ImplicitlyCopyable):
    var dash: Int
    var gap: Int
    var dots: Bool


struct DashPanel(Movable):
    var guide: DashGuide
    var pairs: List[Pair]
    var active: Int
    var editing: Bool
    var phase: Int
    var fit: Bool

    def __init__(out self, path: BezierPath, width: Float64) raises:
        self.guide = DashGuide(path)
        self.pairs = [Pair(min(256,max(24,Int(width*3))),min(512,max(16,Int(width*2))),False)]
        self.active = 0
        self.editing = False
        self.phase = 0
        self.fit = False

    def pattern(self) -> DashPattern:
        var result = DashPattern(0,0,Float64(self.phase)/100,self.fit)
        result.count = len(self.pairs)*2
        for i in range(len(self.pairs)):
            var pair = self.pairs[i]
            result.lengths[2*i] = 0 if pair.dots else Float64(pair.dash)
            result.lengths[2*i+1] = Float64(pair.gap)
        return result

    def has_dots(self) -> Bool:
        for pair in self.pairs:
            if pair.dots:
                return True
        return False

    def only_dots(self) -> Bool:
        for pair in self.pairs:
            if not pair.dots:
                return False
        return True

    def change(mut self, id: Int, x: Float32) -> Bool:
        if id == PAIRS:
            self.editing = not self.editing
            return False
        elif self.editing and SELECT <= id < SELECT+len(self.pairs):
            self.active = id-SELECT
            return False
        elif id == ADD and self.editing and len(self.pairs) < MAX_PAIRS:
            var source = self.pairs[self.active]
            self.active = len(self.pairs)
            self.pairs.append(Pair(max(1,source.dash//3),source.gap,False))
        elif id == REMOVE and self.editing and len(self.pairs) > 1:
            _ = self.pairs.pop(self.active)
            self.active = min(self.active,len(self.pairs)-1)
        elif id == DOTS:
            self.pairs[self.active].dots = not self.pairs[self.active].dots
        elif id == FIT:
            self.fit = not self.fit
        elif not (x >= 0 and x <= 1):
            return False
        elif id == LENGTH and not self.pairs[self.active].dots:
            self.pairs[self.active].dash = 1+Int(x*255+0.5)
        elif id == GAP:
            self.pairs[self.active].gap = 1+Int(x*511+0.5)
        elif id == PHASE and not self.fit:
            self.phase = Int(x*99+0.5)
        else:
            return False
        return True

    def selectors(self, x: Float32, y: Float32, step: Float32,
                  chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        for i in range(MAX_PAIRS):
            var selected = self.active == i
            var id = Int32(SELECT+i)
            h.button(id,x+Float32(i)*step,y,step-4,44,String("Pair ",i+1),"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,i < len(self.pairs),selected)
        h.button(ADD,x,y+52,step*1.5-4,44,"Add pair","",h.STYLE_TOOL,panel,paper,14)
        h.button(REMOVE,x+step*1.5,y+52,step*1.5-4,44,"Remove pair","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(ADD,len(self.pairs) < MAX_PAIRS,False)
        h.control_state(REMOVE,len(self.pairs) > 1,False)

    def controls(self, x: Float32, bottom: Float32, rail: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var pair = self.pairs[self.active]
        var y = bottom-148
        h.rect(x-8,y-6,rail+16,158,12,chrome)
        var key = min(Float32(86),rail/4)
        h.button(DOTS,x,y,key-4,44,"Dots","",h.STYLE_TOOL,
                 accent if pair.dots else panel,chrome if pair.dots else paper,14)
        h.control_state(DOTS,True,pair.dots)
        h.text(5,x+key,y,80,44,String("Dash ",0 if pair.dots else pair.dash),14,color=paper)
        h.slider(LENGTH,x+key+80,y,rail-key-80,44,"Dash length",Float32(pair.dash-1)/255,accent,panel)
        h.control_state(LENGTH,not pair.dots,False)
        y += 50
        h.button(FIT,x,y,key-4,44,"Fit","",h.STYLE_TOOL,
                 accent if self.fit else panel,chrome if self.fit else paper,14)
        h.control_state(FIT,True,self.fit)
        h.text(6,x+key,y,80,44,String("Gap ",pair.gap),14,color=paper)
        h.slider(GAP,x+key+80,y,rail-key-80,44,"Dash gap",Float32(pair.gap-1)/511,accent,panel)
        y += 50
        h.button(PAIRS,x,y,key-4,44,"Ends" if self.editing else "Pairs","",h.STYLE_TOOL,
                 accent if self.editing else panel,chrome if self.editing else paper,14)
        if self.fit:
            var label = String("Fit to corners" if self.guide.polygon and len(self.guide.measure._samples) > 2 else ("Fit to seam" if self.guide.measure.closed else "Fit to ends"))
            h.text(7,x+key,y,rail-key,44,label,14,align=h.ALIGN_CENTER,color=paper)
        else:
            h.text(7,x+key,y,90,44,String("Phase ",self.phase,"%"),14,color=paper)
            h.slider(PHASE,x+key+90,y,rail-key-90,44,"Dash phase",Float32(self.phase)/99,accent,panel)
