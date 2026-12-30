"""Local controls for the nested Points transform preview."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.anchor_set import AnchorTransform

comptime SHOW = 623
comptime ANGLE = 624
comptime SCALE = 625
comptime LEFT = 626
comptime RIGHT = 627
comptime HALF = 628
comptime DOUBLE = 629
comptime CENTER = 630
comptime FLIP_X = 631
comptime FLIP_Y = 632
comptime BACK = 633
comptime SET = 634


def adjust(mut d: AnchorTransform, id: Int, value: Float32):
    var f = min(Float32(1),max(Float32(0),value))
    if id == ANGLE:
        d.degrees = Int(f*360+0.5)-180
    elif id == SCALE:
        d.percent = 25+Int(f*175+0.5)
    elif id == LEFT or id == RIGHT:
        d.degrees += 90 if id == RIGHT else -90
        if d.degrees > 180:
            d.degrees -= 360
        if d.degrees < -180:
            d.degrees += 360
    elif id == HALF:
        d.percent = max(25,(d.percent+1)//2)
    elif id == DOUBLE:
        d.percent = min(200,d.percent*2)
    elif id == CENTER:
        d.pivot = d.center
    elif id == FLIP_X:
        d.flip_x = not d.flip_x
    elif id == FLIP_Y:
        d.flip_y = not d.flip_y


def controls(d: AnchorTransform, x: Float32, bottom: Float32, width: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32, active: Bool):
    h.rect(x-8,bottom-100,width+16,160,12,chrome)
    for row in range(2):
        var rotation = row == 0
        var y = bottom-92+50*Float32(row)
        var label = String(d.degrees,"°") if rotation else String(d.percent,"%")
        h.text(Int32(10+row),x+2,y,58,44,label,16,weight=h.WEIGHT_BOLD,color=paper)
        var f = Float32(d.degrees+180)/360 if rotation else Float32(d.percent-25)/175
        h.slider(Int32(ANGLE+row),x+61,y,width-164,44,
                 "Point rotation" if rotation else "Point scale",f,accent,panel)
        h.control_state(Int32(ANGLE+row),not active,False)
        var id = LEFT+row*2
        h.button(Int32(id),x+width-92,y,44,44,"Turn left" if rotation else "Half",
                 icons.ROTATE_LEFT if rotation else "",h.STYLE_TOOL,panel,paper,14)
        h.button(Int32(id+1),x+width-44,y,44,44,"Turn right" if rotation else "Twice",
                 icons.ROTATE_RIGHT if rotation else "",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(id),not active,False)
        h.control_state(Int32(id+1),not active,False)
    var step = (width+4)/5
    for i in range(5):
        var id = CENTER+i
        var label = String("Center")
        if id == FLIP_X or id == FLIP_Y:
            label = "Flip X" if id == FLIP_X else "Flip Y"
        elif id == BACK:
            label = "Back"
        elif id == SET:
            label = "Set"
        var on = (id == FLIP_X and d.flip_x) or (id == FLIP_Y and d.flip_y)
        var lit = on or id == SET
        h.button(Int32(id),x+Float32(i)*step,bottom+8,step-4,44,label,"",h.STYLE_TOOL,
                 accent if lit else panel,chrome if lit else paper,14)
        h.control_state(Int32(id),not active and (id != SET or d.ready),on)


def overlay(d: AnchorTransform, x: Float32, y: Float32, scale: Float32):
    var u = x+scale*Float32(d.pivot.x)
    var v = y+scale*Float32(d.pivot.y)
    var ink = UInt32(0xC84811FF)
    h.rect(u-11,v-11,22,22,11,0xFFFFFFFF)
    h.rect(u-9,v-9,18,18,9,ink)
    h.rect(u-6,v-6,12,12,6,0xFFFFFFFF)
    h.line(u-15,v,u+15,v,2,ink)
    h.line(u,v-15,u,v+15,2,ink)
