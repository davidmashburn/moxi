"""A screen-sized closing target for freehand paths."""
from moxi import app_host as h
from moxi_vector.pencil import PencilMode, PencilClosure

comptime OPEN = 585
comptime RADIUS = OPEN+3
comptime SHAPES = 753


def change(mut settings: PencilClosure, id: Int):
    if id == RADIUS and settings.mode != PencilMode.OPEN:
        settings.radius = 24 if settings.radius == 12 else 4 if settings.radius == 24 else 12
    elif OPEN <= id < RADIUS:
        settings.mode = PencilMode(id-OPEN)


def controls(settings: PencilClosure, shapes: Bool, x: Float32, y: Float32, rail: Float32, idle: Bool,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var step = (rail+4)/5
    for i in range(4):
        var id = OPEN+i
        var active = i == settings.mode.value
        var label = String("Open" if i == 0 else "Loop" if i == 1 else "Fill loop")
        if id == RADIUS:
            label = String(settings.radius," pt")
        h.button(Int32(id),x+Float32(i)*step,y,step-4,44,label,"",h.STYLE_TOOL,
                 accent if active else panel,chrome if active else paper,14)
        h.control_state(Int32(id),idle and (id != RADIUS or settings.mode != PencilMode.OPEN),active)
    h.button(SHAPES,x+4*step,y,step-4,44,"Shapes","",h.STYLE_TOOL,
             accent if shapes else panel,chrome if shapes else paper,14)
    h.control_state(SHAPES,idle,shapes)


def target(x: Float32, y: Float32, radius: Int, ready: Bool):
    var r = Float32(radius)
    h.stroke_ellipse(x-r,y-r,2*r,2*r,4,0xFFFFFFFF)
    h.stroke_ellipse(x-r,y-r,2*r,2*r,2,UInt32(0x00805EFF if ready else 0x225DD8FF))
    if ready:
        h.ellipse(x-2,y-2,4,4,0x00805EFF)
