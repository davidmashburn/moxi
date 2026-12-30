"""A shared size for the straight corners in a point selection."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.point_corners import SelectedCorners
from moxi_vector.corners import CornerStyle, MAX_CORNER_SIZE
from corner_guide import draw_grip

comptime SHOW = 665
comptime ROUND = 666
comptime BEVEL = 667
comptime INVERTED = 668
comptime LESS = 669
comptime MORE = 670
comptime SLIDER = 671
comptime BACK = 672
comptime SET = 673
comptime MAX_GRIPS = 64


def adjust(mut d: SelectedCorners, id: Int, value: Float32):
    if ROUND <= id <= INVERTED:
        d.style = CornerStyle(id-ROUND)
    elif id == MORE or id == LESS:
        d.size = max(1,min(MAX_CORNER_SIZE,d.size+(1 if id == MORE else -1)))
    elif id == SLIDER and value >= 0 and value <= 1:
        d.size = 1+Int(value*Float32(MAX_CORNER_SIZE-1)+0.5)


def stride(d: SelectedCorners) -> Int:
    return max(1,(len(d.sites)+MAX_GRIPS-1)//MAX_GRIPS)


def overlay(d: SelectedCorners, x: Float32, y: Float32, scale: Float32):
    for i in range(0,len(d.sites),stride(d)):
        draw_grip(d.sites[i].grip,d.size,x,y,scale)


def grip_at(d: SelectedCorners, x: Float64, y: Float64, scale: Float64) -> Int:
    var hit = -1
    var best = Float64(22*22)
    for i in range(0,len(d.sites),stride(d)):
        var g = d.sites[i].grip
        var r = g.reach(d.size,scale)
        var dx = (x-g.x-r*g.nx)*scale
        var dy = (y-g.y-r*g.ny)*scale
        var dist = dx*dx+dy*dy
        if dist <= best:
            best = dist
            hit = i
    return hit


def controls(d: SelectedCorners, x: Float32, bottom: Float32, width: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32, active: Bool):
    h.rect(x-8,bottom-54,width+16,114,12,chrome)
    var y = bottom-46
    h.button(LESS,x,y,44,44,"Smaller corner",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
    h.button(MORE,x+width-44,y,44,44,"Larger corner",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
    h.control_state(LESS,not active and d.size > 1,False)
    h.control_state(MORE,not active and d.size < MAX_CORNER_SIZE,False)
    h.slider(SLIDER,x+50,y,width-100,44,"Corner size",Float32(d.size-1)/Float32(MAX_CORNER_SIZE-1),accent,panel)
    h.control_state(SLIDER,not active,False)
    var step = (width+4)/5
    for i in range(5):
        var id = ROUND+i if i < 3 else BACK+i-3
        var label = String("Round")
        if id == BEVEL:
            label = "Bevel"
        elif id == INVERTED:
            label = "Invert"
        elif id == BACK:
            label = "Back"
        elif id == SET:
            label = "Set"
        var chosen = i == d.style.value
        var lit = chosen or id == SET
        h.button(Int32(id),x+Float32(i)*step,bottom+8,step-4,44,label^,"",h.STYLE_TOOL,
                 accent if lit else panel,chrome if lit else paper,14)
        h.control_state(Int32(id),not active and (id != SET or d.ready),chosen)
