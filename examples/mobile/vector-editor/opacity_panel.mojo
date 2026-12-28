"""Preview group opacity and blending until the artist commits one layer edit."""
from moxi.compositing import BlendMode
from moxi import app_host as h
from moxi import tool_icons as icons

comptime SHOW = 238
comptime LESS = 239
comptime SLIDER = 240
comptime MORE = 241
comptime CANCEL = 242
comptime APPLY = 243


comptime PREVIOUS = 541
comptime NEXT = 542
comptime RESET = 543


def cycle(mode: BlendMode, id: Int32) -> BlendMode:
    if id == RESET:
        return BlendMode.NORMAL
    if id == PREVIOUS:
        return BlendMode((mode.value+BlendMode.COUNT-1)%BlendMode.COUNT)
    if id == NEXT:
        return BlendMode((mode.value+1)%BlendMode.COUNT)
    return mode


def label(mode: BlendMode) -> String:
    if mode == BlendMode.MULTIPLY:
        return "Multiply"
    if mode == BlendMode.SCREEN:
        return "Screen"
    if mode == BlendMode.OVERLAY:
        return "Overlay"
    if mode == BlendMode.DARKEN:
        return "Darken"
    if mode == BlendMode.LIGHTEN:
        return "Lighten"
    if mode == BlendMode.COLOR_DODGE:
        return "Color Dodge"
    if mode == BlendMode.COLOR_BURN:
        return "Color Burn"
    if mode == BlendMode.SOFT_LIGHT:
        return "Soft Light"
    if mode == BlendMode.HARD_LIGHT:
        return "Hard Light"
    if mode == BlendMode.DIFFERENCE:
        return "Difference"
    if mode == BlendMode.EXCLUSION:
        return "Exclusion"
    if mode == BlendMode.HUE:
        return "Hue"
    if mode == BlendMode.SATURATION:
        return "Saturation"
    if mode == BlendMode.COLOR:
        return "Color"
    if mode == BlendMode.LUMINOSITY:
        return "Luminosity"
    return "Normal"


def adjust(value: Int, id: Int32, x: Float32) -> Int:
    if id == LESS:
        return max(1,value-1)
    if id == MORE:
        return min(100,value+1)
    if id == SLIDER and x >= 0 and x <= 1:
        return 1+Int(99*x+0.5)
    return value


def controls(value: Int, original: Int, mode: BlendMode, saved: BlendMode, x: Float32, bottom: Float32, rail: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
    var y = bottom-44
    h.rect(x-8,y-58,rail+16,162,12,chrome)
    h.button(PREVIOUS,x,y-50,44,44,"Previous blend mode",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
    h.button(NEXT,x+rail-44,y-50,44,44,"Next blend mode",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
    h.button(RESET,x+50,y-50,rail-100,44,label(mode),"",h.STYLE_TOOL,panel,paper,15)
    h.control_state(RESET,mode != BlendMode.NORMAL,False)
    h.button(LESS,x,y,44,44,"Less opacity",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
    h.button(MORE,x+rail-44,y,44,44,"More opacity",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
    h.control_state(LESS,value > 1,False)
    h.control_state(MORE,value < 100,False)
    h.slider(SLIDER,x+50,y,rail-100,44,"Layer opacity",Float32(value-1)/99,accent,panel)
    var side = min(rail/4,Float32(88))
    h.button(CANCEL,x,bottom+6,side,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
    h.text(3,x+side,bottom+6,rail-2*side,44,String("Opacity ",value,"%"),15,
           weight=h.WEIGHT_BOLD,align=h.ALIGN_CENTER,color=paper)
    h.button(APPLY,x+rail-side,bottom+6,side,44,"Apply","",h.STYLE_TOOL,accent,chrome,14)
    h.control_state(APPLY,writable and (value != original or mode != saved),False)
