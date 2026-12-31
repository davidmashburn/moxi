"""Select an output channel and edit its three signed input gains."""
from moxi import app_host as h
from moxi.pixel_levels import RED, GREEN, BLUE
from moxi.pixel_mixer import PixelMixer, LIMIT
from level_tools import name


comptime OUTPUT = 1034
comptime RESET = OUTPUT+3
comptime GAIN = RESET+1
comptime DECREASE = GAIN+3
comptime INCREASE = DECREASE+3
comptime PRESERVE = INCREASE+3
comptime RESET_ALL = PRESERVE+1


def change(mut spec: PixelMixer, output: Int, id: Int32, x: Float32):
    if id == RESET_ALL:
        spec = PixelMixer()
    elif id == PRESERVE:
        spec.preserve = not spec.preserve
    elif id == RESET:
        spec[output] = PixelMixer()[output]
    elif GAIN <= Int(id) < PRESERVE:
        var channel = RED+(Int(id)-GAIN)%3
        var row = spec[output]
        var value = row.red if channel == RED else row.green if channel == GREEN else row.blue
        if id < DECREASE:
            value = Int(h.clamp(x,0,1)*Float32(2*LIMIT)+0.5)-LIMIT
        elif id < INCREASE:
            value = max(-LIMIT,value-1)
        else:
            value = min(LIMIT,value+1)
        if channel == RED:
            row.red = value
        elif channel == GREEN:
            row.green = value
        else:
            row.blue = value
        spec[output] = row


def controls(spec: PixelMixer, output: Int, idle: Bool, left: Float32, bottom: Float32, rail: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var top = bottom-244
    h.rect(left-8,top-8,rail+16,258,12,chrome)
    var span = (rail+4)/4
    for i in range(4):
        var id = Int32(OUTPUT+i)
        var active = RED+i == output
        h.button(id,left+Float32(i)*span,top,span-4,44,"Reset" if id == RESET else name(RED+i),
                 "",h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
        h.control_state(id,idle and (id != RESET or spec[output] != PixelMixer()[output]),active)
    var row = spec[output]
    for i in range(3):
        var y = top+50*Float32(1+i)
        var channel = RED+i
        var label = name(channel)
        var short = "R" if channel == RED else "G" if channel == GREEN else "B"
        var gain = row.red if channel == RED else row.green if channel == GREEN else row.blue
        var caption = String(label," ",gain,"%")
        h.text(Int32(5+i),left+2,y,100,44,caption,14,color=paper)
        h.button(Int32(DECREASE+i),left+104,y,44,44,String(short,"−"),"",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(DECREASE+i),idle and gain > -LIMIT,False)
        h.slider(Int32(GAIN+i),left+156,y,rail-208,44,String(label," input"),
                 Float32(gain+LIMIT)/Float32(2*LIMIT),accent,panel)
        h.control_state(Int32(GAIN+i),idle,False)
        h.button(Int32(INCREASE+i),left+rail-44,y,44,44,String(short,"+"),"",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(INCREASE+i),idle and gain < LIMIT,False)
    var split = (rail+4)*0.62
    h.button(PRESERVE,left,bottom-44,split-4,44,"Preserve luminosity","",h.STYLE_TOOL,
             accent if spec.preserve else panel,chrome if spec.preserve else paper,14)
    h.control_state(PRESERVE,idle,spec.preserve)
    h.button(RESET_ALL,left+split,bottom-44,rail-split,44,"Reset all","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(RESET_ALL,idle and spec != PixelMixer(),False)
