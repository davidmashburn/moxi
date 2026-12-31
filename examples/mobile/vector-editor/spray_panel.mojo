"""Flow per impression and extra spray while the brush is held."""
from moxi import app_host as h
from moxi.pixel_flow import MAX_FLOW
from moxi_vector.airbrush import Airbrush, DEFAULT_RATE, MOTION_ONLY, MAX_RATE


comptime OPEN = 1240
comptime OFF = OPEN+1
comptime TIMED = OFF+1
comptime MOVING = TIMED+1
comptime FLOW = MOVING+1
comptime RATE = FLOW+1
comptime BACK = RATE+1


struct SprayPanel(ImplicitlyCopyable):
    var expanded: Bool
    var mode: Int
    var flow: Int
    var rate: Int

    def __init__(out self):
        self.expanded = False
        self.mode = OFF
        self.flow = 15
        self.rate = DEFAULT_RATE

    def active(self) -> Bool:
        return self.mode != OFF

    def settings(self) -> Airbrush:
        if not self.active():
            return Airbrush()
        return Airbrush((self.flow*MAX_FLOW+50)//100,MOTION_ONLY if self.mode == MOVING else self.rate)

    def action(mut self, id: Int, x: Float32) -> Bool:
        if id == BACK:
            self.expanded = False
        elif OFF <= id <= MOVING:
            self.mode = id
        elif id == FLOW and self.active():
            self.flow = 1+Int(h.clamp(x,0,1)*99+0.5)
        elif id == RATE and self.mode == TIMED:
            self.rate = 1+Int(h.clamp(x,0,1)*Float32(MAX_RATE-1)+0.5)
        else:
            return False
        return True

    def controls(self, left: Float32, bottom: Float32, rail: Float32, done: Int32,
                 idle: Bool, chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var cell = (rail+4)/3
        for key in range(OFF,MOVING+1):
            var chosen = self.mode == key
            var name = String("Off" if key == OFF else "Airbrush" if key == TIMED else "Motion only")
            h.button(Int32(key),left+Float32(key-OFF)*cell,bottom-194,cell-4,44,name^,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(Int32(key),idle,chosen)
        h.text(5,left,bottom-144,96,44,String("Flow ",self.flow,"%"),14,color=paper)
        h.slider(FLOW,left+96,bottom-144,rail-96,44,"Airbrush flow",Float32(self.flow-1)/99,accent,panel)
        h.control_state(FLOW,idle and self.active(),False)
        h.text(6,left,bottom-94,96,44,String("Rate ",self.rate,"/s"),14,color=paper)
        h.slider(RATE,left+96,bottom-94,rail-96,44,"Airbrush rate",Float32(self.rate-1)/(MAX_RATE-1),accent,panel)
        h.control_state(RATE,idle and self.mode == TIMED,False)
        h.button(BACK,left,bottom-44,72,44,"Back","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(BACK,idle,False)
        var hint = String("Hold to build up" if self.mode == TIMED else "Drag to build up" if self.active() else "Spray off")
        h.text(7,left+76,bottom-44,rail-152,44,hint^,14,align=h.ALIGN_CENTER,color=paper)
        h.button(done,left+rail-72,bottom-44,72,44,"Done","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(done,idle,False)
