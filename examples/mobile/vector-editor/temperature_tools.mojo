"""Choose the original and intended white points in kelvin."""
from moxi import app_host as h
from moxi.pixel_temperature import MIN_K, MAX_K, PixelTemperature


comptime ORIGINAL = 1051
comptime INTENDED = ORIGINAL+1
comptime DOWN = INTENDED+1
comptime UP = DOWN+1
comptime SLIDER = UP+1
comptime PRESET = SLIDER+1
comptime OPTIONS = 4
comptime SWAP = PRESET+OPTIONS
comptime RESET = SWAP+1
comptime STEP = 50
comptime TICKS = (MAX_K-MIN_K)//STEP


def _preset(i: Int) -> Int:
    return 3200 if i == 0 else 5000 if i == 1 else 6500 if i == 2 else 8000


def change(mut spec: PixelTemperature, original: Bool, id: Int32, x: Float32):
    if id == RESET:
        spec = PixelTemperature()
        return
    if id == SWAP:
        spec = PixelTemperature(spec.intended,spec.original)
        return
    var k = spec.original if original else spec.intended
    if id == SLIDER:
        k = MIN_K+STEP*Int(h.clamp(x,0,1)*Float32(TICKS)+0.5)
    elif id == DOWN:
        k = max(MIN_K,k-STEP)
    elif id == UP:
        k = min(MAX_K,k+STEP)
    elif PRESET <= Int(id) < SWAP:
        k = _preset(Int(id)-PRESET)
    if original:
        spec.original = k
    else:
        spec.intended = k


def controls(spec: PixelTemperature, original: Bool, idle: Bool, left: Float32, bottom: Float32,
             rail: Float32, chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var top = bottom-194
    h.rect(left-8,top-8,rail+16,208,12,chrome)
    var split = (rail+4)/2
    for i in range(2):
        var id = Int32(ORIGINAL+i)
        var active = (id == ORIGINAL) == original
        var label = String("Original " if id == ORIGINAL else "Intended ",
                           spec.original if id == ORIGINAL else spec.intended," K")
        h.button(id,left+Float32(i)*split,top,split-4,44,label,"",h.STYLE_TOOL,
                 accent if active else panel,chrome if active else paper,14)
        h.control_state(id,idle,active)
    var k = spec.original if original else spec.intended
    h.button(DOWN,left,top+50,52,44,"−50","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(DOWN,idle and k > MIN_K,False)
    h.button(UP,left+rail-52,top+50,52,44,"+50","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(UP,idle and k < MAX_K,False)
    h.slider(SLIDER,left+60,top+50,rail-120,44,"Original temperature" if original else "Intended temperature",
             Float32(k-MIN_K)/Float32(MAX_K-MIN_K),accent,panel)
    h.control_state(SLIDER,idle,False)
    for i in range(OPTIONS):
        var id = Int32(PRESET+i)
        var active = k == _preset(i)
        h.button(id,left+Float32(i)*split/2,top+100,split/2-4,44,String(_preset(i)," K"),"",h.STYLE_TOOL,
                 accent if active else panel,chrome if active else paper,14)
        h.control_state(id,idle,active)
    h.button(SWAP,left,bottom-44,split-4,44,"Swap","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(SWAP,idle and spec.original != spec.intended,False)
    h.button(RESET,left+split,bottom-44,split-4,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(RESET,idle and spec != PixelTemperature(),False)
