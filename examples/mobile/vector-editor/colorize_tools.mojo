"""Shared Colorize controls for pixel edits and editable layer effects."""
from moxi import app_host as h
from moxi.pixel_colorize import PixelColorize


comptime ADJUST = 1512
comptime EFFECT = ADJUST+1
comptime HUE = EFFECT+1
comptime SATURATION = HUE+1
comptime LIGHTNESS = SATURATION+1
comptime LOWER = LIGHTNESS+1
comptime RAISE = LOWER+3
comptime SEPIA = RAISE+3
comptime BLUE = SEPIA+1
comptime GRAY = BLUE+1
comptime RESET = GRAY+1


def _preset(id: Int32) -> PixelColorize:
    if id == SEPIA:
        return PixelColorize(30,40)
    if id == BLUE:
        return PixelColorize(215,75)
    if id == GRAY:
        return PixelColorize(0,0)
    return PixelColorize()


def change(mut spec: PixelColorize, id: Int32, x: Float32):
    if SEPIA <= Int(id) <= RESET:
        spec = _preset(id)
        return
    if not HUE <= Int(id) < SEPIA:
        return
    var channel = HUE+(Int(id)-HUE)%3
    var low = -100 if channel == LIGHTNESS else 0
    var high = 360 if channel == HUE else 100
    var v = spec.hue if channel == HUE else spec.saturation if channel == SATURATION else spec.lightness
    if id < LOWER:
        v = low+Int(h.clamp(x,0,1)*Float32(high-low)+0.5)
    else:
        v = min(high,max(low,v+(-1 if id < RAISE else 1)))
    if channel == HUE:
        spec.hue = v
    elif channel == SATURATION:
        spec.saturation = v
    else:
        spec.lightness = v


def controls(spec: PixelColorize, idle: Bool, left: Float32, bottom: Float32, rail: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var top = bottom-194
    h.rect(left-8,top-8,rail+16,208,12,chrome)
    for i in range(3):
        var id = Int32(HUE+i)
        var y = top+50*Float32(i)
        var low = -100 if id == LIGHTNESS else 0
        var high = 360 if id == HUE else 100
        var v = spec.hue if id == HUE else spec.saturation if id == SATURATION else spec.lightness
        var label = String("Hue " if id == HUE else "Sat " if id == SATURATION else "Light ",v,"°" if id == HUE else "%")
        h.text(Int32(5+i),left,y,91,44,label,14,color=paper)
        h.button(Int32(LOWER+i),left+92,y,44,44,"−","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(LOWER+i),idle and v > low,False)
        h.button(Int32(RAISE+i),left+rail-44,y,44,44,"+","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(RAISE+i),idle and v < high,False)
        var name = "Colorize hue" if id == HUE else "Colorize saturation" if id == SATURATION else "Colorize lightness"
        h.slider(id,left+142,y,rail-192,44,name,Float32(v-low)/Float32(high-low),accent,panel)
        h.control_state(id,idle,False)
    var step = (rail+4)/4
    for i in range(4):
        var id = Int32(SEPIA+i)
        var active = spec == _preset(id)
        var name = "Sepia" if id == SEPIA else "Blue" if id == BLUE else "Gray" if id == GRAY else "Reset"
        h.button(id,left+step*Float32(i),bottom-44,step-4,44,name,"",h.STYLE_TOOL,
                 accent if active and id != RESET else panel,chrome if active and id != RESET else paper,14)
        h.control_state(id,idle and not active,active and id != RESET)
