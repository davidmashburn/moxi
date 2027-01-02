"""Pick the background to remove and fine-tune the transition to opaque ink."""
from moxi import app_host as h
from moxi.pixel_color_to_alpha import ColorToAlpha


comptime WHITE = 1130
comptime BLACK = WHITE+1
comptime INK = BLACK+1
comptime RESET = INK+1
comptime TRANSPARENT = RESET+1
comptime OPAQUE = TRANSPARENT+1


def change(mut spec: ColorToAlpha, ink: UInt32, id: Int32, x: Float32):
    if id == RESET:
        spec = ColorToAlpha()
    elif id == WHITE:
        spec.color = 0xFFFFFFFF
    elif id == BLACK:
        spec.color = 0x000000FF
    elif id == INK:
        spec.color = ink | 255
    elif id == TRANSPARENT:
        spec.transparent = min(spec.opaque-1,Int(h.clamp(x,0,1)*255+0.5))
    elif id == OPAQUE:
        spec.opaque = max(spec.transparent+1,Int(h.clamp(x,0,1)*255+0.5))


def controls(spec: ColorToAlpha, idle: Bool, left: Float32, bottom: Float32,
             rail: Float32, chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var top = bottom-194
    h.rect(left-8,top-8,rail+16,208,12,chrome)
    h.rect(left+4,top+7,30,30,6,paper)
    h.rect(left+6,top+9,26,26,4,spec.color)
    var rgb = String("Color to alpha · ",spec.color >> 24,", ",(spec.color >> 16) & 255,
                     ", ",(spec.color >> 8) & 255)
    h.text(4,left+44,top,rail-44,44,rgb,14,color=paper)
    var step = (rail+4)/4
    for i in range(4):
        var id = Int32(WHITE+i)
        var active = ((id == WHITE and spec.color == 0xFFFFFFFF)
                      or (id == BLACK and spec.color == 0x000000FF)
                      or (id == INK and spec.color != 0xFFFFFFFF and spec.color != 0x000000FF))
        var label = String("White" if id == WHITE else "Black" if id == BLACK else "Ink color" if id == INK else "Reset")
        h.button(id,left+Float32(i)*step,top+50,step-4,44,label,"",h.STYLE_TOOL,
                 accent if active else panel,chrome if active else paper,14)
        h.control_state(id,idle and (id != RESET or spec != ColorToAlpha()),active)
    for i in range(2):
        var id = Int32(TRANSPARENT+i)
        var value = spec.transparent if i == 0 else spec.opaque
        var y = top+100+Float32(i)*50
        var label = String("Transparent " if i == 0 else "Opaque ",value)
        h.text(4,left+4,y,126,44,label,14,color=paper)
        h.slider(id,left+130,y,rail-130,44,"Transparent range" if i == 0 else "Opaque range",
                 Float32(value)/255,accent,panel)
        h.control_state(id,idle,False)
