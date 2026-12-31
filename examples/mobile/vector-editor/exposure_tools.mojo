"""Exposure compensation in hundredths of a stop and linear black offset."""
from moxi import app_host as h
from moxi.pixel_adjustment import STOP, MAX_EXPOSURE, BLACK_SCALE, BLACK_LIMIT


comptime LOWER = 1027
comptime DARKER = LOWER+1
comptime RESET = DARKER+1
comptime LIGHTER = RESET+1
comptime RAISE = LIGHTER+1
comptime STOPS = RAISE+1
comptime BLACK = STOPS+1


def ev(value: Int) -> String:
    var n = abs(value)
    return String("−" if value < 0 else "+" if value else "",n//STOP,".",(n//10)%10,n%10," EV")


def offset(value: Int) -> String:
    var n = abs(value)
    return String("−" if value < 0 else "+" if value else "",n//BLACK_SCALE,".",(n//100)%10,(n//10)%10,n%10)


def change(mut value: Int, mut black: Int, id: Int32, x: Float32):
    if id == RESET:
        value = 0
        black = 0
    elif id == STOPS:
        value = Int(h.clamp(x,0,1)*Float32(2*MAX_EXPOSURE)+0.5)-MAX_EXPOSURE
    elif id == BLACK:
        black = Int(h.clamp(x,0,1)*Float32(2*BLACK_LIMIT)+0.5)-BLACK_LIMIT
    else:
        var step = (-STOP if id == LOWER else -1 if id == DARKER else
                    1 if id == LIGHTER else STOP if id == RAISE else 0)
        value = min(MAX_EXPOSURE,max(-MAX_EXPOSURE,value+step))


def controls(value: Int, black: Int, idle: Bool, left: Float32, bottom: Float32, rail: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var top = bottom-144
    h.rect(left-8,top-8,rail+16,158,12,chrome)
    var cell = (rail+4)/5
    for i in range(5):
        var id = Int32(LOWER+i)
        var label = ("−1 EV" if id == LOWER else "−0.01" if id == DARKER else
                     "Reset" if id == RESET else "+0.01" if id == LIGHTER else "+1 EV")
        var enabled = (value > -MAX_EXPOSURE if id < RESET else value < MAX_EXPOSURE
                       if id > RESET else value != 0 or black != 0)
        h.button(id,left+cell*Float32(i),top,cell-4,44,label,"",h.STYLE_TOOL,panel,paper,14)
        h.control_state(id,idle and enabled,False)
    for i in range(2):
        var id = Int32(STOPS+i)
        var y = top+50*Float32(i+1)
        var amount = value if id == STOPS else black
        var limit = MAX_EXPOSURE if id == STOPS else BLACK_LIMIT
        var label = "Exposure stops" if id == STOPS else "Black level"
        var caption = ev(value) if id == STOPS else String("Black ",offset(black))
        h.text(Int32(5+i),left+4,y,110,44,caption,14,color=paper)
        h.slider(id,left+118,y,rail-118,44,label,Float32(amount+limit)/Float32(2*limit),accent,panel)
        h.control_state(id,idle,False)
