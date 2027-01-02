"""Controls for expanding the selected path into ordinary editable nodes."""
from moxi import app_host as h
from moxi_vector.bezier import BezierKind, BezierPath
from moxi_vector.edge_effect import EdgeEffect, MAX_SIZE, SEED_PERIOD, MAX_TURN, MIN_REACH, MAX_REACH

comptime SHOW = 740
comptime ZIGZAG = 741
comptime ROUGHEN = 742
comptime SMOOTH = 743
comptime FLIP = 744
comptime SIZE = 745
comptime CYCLES = 746
comptime SHUFFLE = 747
comptime PUCKER = 1565
comptime BLOAT = 1566
comptime AMOUNT = 1567
comptime LESS = 1568
comptime RESET = 1569
comptime MORE = 1570
comptime EVEN = 1571
comptime TWIST = 1574
comptime TURN = 1575
comptime REACH = 1576
comptime DEFAULT_TURN = 90
comptime DEFAULT_REACH = 100
comptime DEFAULT_AMOUNT = 30


def handles(id: Int) -> Bool:
    return SHOW <= id <= SHUFFLE or PUCKER <= id <= EVEN or TWIST <= id <= REACH


def name(mode: Int) -> String:
    return String("Zig Zag" if mode == ZIGZAG else "Roughen" if mode == ROUGHEN
                  else "Pucker" if mode == PUCKER else "Twist" if mode == TWIST else "Bloat")


struct EdgePanel(ImplicitlyCopyable):
    var settings: EdgeEffect
    var maximum: Int
    var mode: Int
    var amount: Int
    var turn: Int
    var reach: Int
    var reverse: Bool
    var curved: Bool
    var by_length: Bool

    def __init__(out self, maximum: Int, path: BezierPath):
        self.turn = DEFAULT_TURN
        self.reach = DEFAULT_REACH
        self.reverse = False
        self.by_length = False
        self.curved = False
        for i in range(path.segment_count()):
            if path._knots[i].outgoing == BezierKind.CUBIC:
                self.curved = True
                break
        self.maximum = maximum
        self.mode = ZIGZAG
        self.amount = DEFAULT_AMOUNT
        self.settings = EdgeEffect(min(3,maximum),12,False,False,False,17351)

    def radial(self) -> Bool:
        return self.mode == PUCKER or self.mode == BLOAT

    def adjust(mut self, id: Int, x: Float32) -> Bool:
        if id == ZIGZAG or id == ROUGHEN or id == PUCKER or id == BLOAT or id == TWIST:
            self.mode = id
            if id == ZIGZAG or id == ROUGHEN:
                self.settings.rough = id == ROUGHEN
        elif self.mode == TWIST:
            if id == TURN and x >= 0 and x <= 1:
                self.turn = 1+Int(x*Float32(MAX_TURN-1)+0.5)
            elif id == REACH and x >= 0 and x <= 1:
                self.reach = MIN_REACH+Int(x*Float32(MAX_REACH-MIN_REACH)+0.5)
            elif id == FLIP:
                self.reverse = not self.reverse
            elif id == RESET:
                self.turn = DEFAULT_TURN
                self.reach = DEFAULT_REACH
                self.reverse = False
            else:
                return False
        elif self.radial():
            if id == AMOUNT and x >= 0 and x <= 1:
                self.amount = 1+Int(x*99+0.5)
            elif id == LESS and self.amount > 1:
                self.amount -= 1
            elif id == MORE and self.amount < 100:
                self.amount += 1
            elif id == RESET:
                self.amount = DEFAULT_AMOUNT
            else:
                return False
        elif id == EVEN and self.curved:
            self.by_length = not self.by_length
        elif id == SMOOTH:
            self.settings.smooth = not self.settings.smooth
        elif id == FLIP:
            self.settings.flip = not self.settings.flip
        elif id == SHUFFLE and self.settings.rough:
            self.settings.seed = 1+Int((Int64(self.settings.seed)*48271)%Int64(SEED_PERIOD-1))
        elif id == SIZE and x >= 0 and x <= 1:
            self.settings.size = Float64(1+Int(x*Float32(MAX_SIZE-1)+0.5))
        elif id == CYCLES and self.maximum > 1 and x >= 0 and x <= 1:
            self.settings.cycles = 1+Int(x*Float32(self.maximum-1)+0.5)
        else:
            return False
        return True

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32):
        var step = (rail+4)/4
        var s = self.settings
        var tab = (rail+4)/5
        for i in range(5):
            var id = ZIGZAG+i if i < 2 else PUCKER+i-2 if i < 4 else TWIST
            var chosen = self.mode == id
            h.button(Int32(id),x+Float32(i)*tab,bottom-146,tab-4,44,name(id),"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,13)
            h.control_state(Int32(id),True,chosen)
        if self.mode == TWIST:
            var width = rail-96-step
            h.text(5,x,bottom-96,94,44,String("Turn ",-self.turn if self.reverse else self.turn,"°"),14,color=paper)
            h.slider(TURN,x+96,bottom-96,width,44,"Twist angle",Float32(self.turn-1)/Float32(MAX_TURN-1),accent,panel)
            h.button(FLIP,x+3*step,bottom-96,step-4,44,"Flip","",h.STYLE_TOOL,
                     accent if self.reverse else panel,chrome if self.reverse else paper,14)
            h.control_state(FLIP,True,self.reverse)
            h.text(6,x,bottom-48,94,44,String("Reach ",self.reach,"%"),14,color=paper)
            h.slider(REACH,x+96,bottom-48,width,44,"Twist reach",
                     Float32(self.reach-MIN_REACH)/Float32(MAX_REACH-MIN_REACH),accent,panel)
            h.button(RESET,x+3*step,bottom-48,step-4,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(RESET,self.reverse or self.turn != DEFAULT_TURN or self.reach != DEFAULT_REACH,False)
            return
        if self.radial():
            h.text(5,x,bottom-96,68,44,String(self.amount,"%"),15,color=paper)
            h.slider(AMOUNT,x+68,bottom-96,rail-68,44,"Edge amount",Float32(self.amount-1)/99,accent,panel)
            var unit = (rail+4)/3
            for i in range(3):
                var id = LESS+i
                var label = String("−1%" if id == LESS else "+1%" if id == MORE else "Reset")
                h.button(Int32(id),x+Float32(i)*unit,bottom-48,unit-4,44,label,"",h.STYLE_TOOL,panel,paper,14)
                h.control_state(Int32(id),self.amount > 1 if id == LESS else self.amount < 100 if id == MORE
                                else self.amount != DEFAULT_AMOUNT,False)
            return
        h.text(5,x,bottom-96,76,44,String("Size ",Int(s.size)),14,color=paper)
        var size_width = rail-76-(2*step if self.curved else step)
        h.slider(SIZE,x+76,bottom-96,size_width,44,"Edge size",Float32(s.size-1)/Float32(MAX_SIZE-1),accent,panel)
        if self.curved:
            h.button(EVEN,x+2*step,bottom-96,step-4,44,"Even","",h.STYLE_TOOL,
                     accent if self.by_length else panel,chrome if self.by_length else paper,13)
            h.control_state(EVEN,True,self.by_length)
        h.button(SMOOTH,x+3*step,bottom-96,step-4,44,"Smooth","",h.STYLE_TOOL,
                 accent if s.smooth else panel,chrome if s.smooth else paper,13)
        h.control_state(SMOOTH,True,s.smooth)
        h.text(6,x,bottom-48,76,44,String("Cycles ",s.cycles),14,color=paper)
        var width = rail-76-(2*step if s.rough else step)
        h.slider(CYCLES,x+76,bottom-48,width,44,"Cycles per segment",
                 Float32(s.cycles-1)/Float32(max(1,self.maximum-1)),accent,panel)
        h.control_state(CYCLES,self.maximum > 1,False)
        h.button(FLIP,x+80+width,bottom-48,step-4,44,"Flip","",h.STYLE_TOOL,
                 accent if s.flip else panel,chrome if s.flip else paper,13)
        h.control_state(FLIP,True,s.flip)
        if s.rough:
            h.button(SHUFFLE,x+3*step,bottom-48,step-4,44,"Shuffle","",h.STYLE_TOOL,panel,paper,13)
