"""Selection and page alignment use the same paint bounds as the selection."""
import blend_panel as bp
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.studio import Studio, MAX_LAYERS, MAX_DRAWING_MARKS
from moxi_vector.arrange import MAX_ARRANGE, MAX_GAP_UNITS
from moxi_vector.visibility import InkBounds

comptime LAYER = 435
comptime BELOW = 436
comptime ABOVE = 437
comptime COLLECT = 438
comptime CANCEL_LAYER = 439
comptime INSIDE = 440
comptime DIVIDE = 414
comptime EXCLUDE = 413
comptime COMPOUND = 409
comptime FLIP_FRONT = 410
comptime BUILDER = 365
comptime COMBINE = 288
comptime UNION = 289
comptime INTERSECT = 290
comptime MINUS_FRONT = 291
comptime MINUS_BACK = 292
comptime BACK = 271
comptime LOWER = 272
comptime RAISE = 273
comptime FRONT = 274
comptime SHOW = 184
comptime HORIZONTAL = 185
comptime VERTICAL = 186
comptime SELECTION = 187
comptime PAGE = 188
comptime DONE = 189
comptime START = 190
comptime CENTER = 191
comptime END = 192
comptime CENTERS = 193
comptime GAPS = 194
comptime KEY = 244
comptime LESS = 245
comptime SLIDER = 246
comptime MORE = 247


def destination(studio: Studio, id: Int) -> Int:
    if id == COLLECT:
        return len(studio.layers) if len(studio.layers) < MAX_LAYERS else -1
    var pos = studio.order.position(studio.current_layer)+(1 if id == ABOVE else -1)
    return studio.order.at(pos) if 0 <= pos < len(studio.layers) else -1


struct ArrangePanel(ImplicitlyCopyable):
    var shown: Bool
    var transferring: Bool
    var combining: Bool
    var vertical: Bool
    var page: Bool
    var key_mode: Bool
    var key: Int
    var key_bounds: InkBounds
    var gap: Int

    def __init__(out self):
        self.transferring = False
        self.shown = False
        self.combining = False
        self.vertical = False
        self.page = False
        self.key_mode = False
        self.key = -1
        self.key_bounds = InkBounds.empty()
        self.gap = 16

    def action(mut self, id: Int, count: Int, x: Float32):
        if id == SHOW or id == COMBINE or id == SELECTION or id == PAGE or id == DONE or id == KEY:
            self.transferring = False
            self.key_mode = id == KEY and count >= 2
            self.key = -1
        if id == SHOW or id == COMBINE:
            self.combining = id == COMBINE
            self.shown = True
            self.page = count == 1
        elif id == DONE:
            self.combining = False
            self.shown = False
        elif id == HORIZONTAL or id == VERTICAL:
            self.vertical = id == VERTICAL
        elif id == SELECTION or id == PAGE:
            self.page = id == PAGE
        elif id == KEY:
            self.page = False
        elif self.key_mode:
            if id == LESS or id == MORE:
                self.gap = max(0,min(MAX_GAP_UNITS,self.gap+(1 if id == MORE else -1)))
            elif id == SLIDER and x >= 0 and x <= 1:
                self.gap = Int(x*Float32(MAX_GAP_UNITS)+0.5)

    def controls(self, studio: Studio, count: Int, slot: Int, x: Float32, bottom: Float32, width: Float32,
                 idle: Bool, writable: Bool, chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        if self.transferring:
            h.rect(x-8,bottom-54,width+16,112,12,chrome)
            var step = (width+4)/3
            if count == 1 and studio.can_draw_inside(slot):
                h.text(2,x+4,bottom-46,step-8,44,String("Layer ",studio.current_layer+1),
                       14,weight=h.WEIGHT_BOLD,color=paper)
                h.button(INSIDE,x+step,bottom-46,step-4,44,"Inside","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(INSIDE,idle and writable,False)
            else:
                h.text(2,x+4,bottom-46,2*step-8,44,String("Move from layer ",studio.current_layer+1),
                       15,weight=h.WEIGHT_BOLD,color=paper)
            h.button(CANCEL_LAYER,x+2*step,bottom-46,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(CANCEL_LAYER,idle,False)
            for i in range(3):
                var id = BELOW+i
                var target = destination(studio,id)
                var name = String("Below" if id == BELOW else "Above")
                if id == COLLECT:
                    name = "New layer"
                elif target >= 0:
                    name = String(name," · ",target+1)
                var available = target >= 0 and (id == COLLECT or studio.editable(target))
                h.button(Int32(id),x+Float32(i)*step,bottom+8,step-4,44,name,"",h.STYLE_TOOL,
                         accent if id == COLLECT else panel,chrome if id == COLLECT else paper,14)
                h.control_state(Int32(id),idle and writable and available and count <= MAX_ARRANGE
                                and len(studio.marks)+count <= MAX_DRAWING_MARKS,False)
            return
        if self.combining:
            var step = (width+4)/2
            h.rect(x-8,bottom-154,width+16,210,12,chrome)
            for i in range(6):
                var id = DIVIDE if i == 5 else (EXCLUDE if i == 4 else UNION+i)
                var name = String("Union" if id == UNION else "Intersect")
                if id == DIVIDE:
                    name = "Divide"
                elif id == EXCLUDE:
                    name = "Exclude"
                elif id >= MINUS_FRONT:
                    name = "Minus Front" if id == MINUS_FRONT else "Minus Back"
                var top = i < 2 or id == EXCLUDE
                var cell = (width+4)/3
                var col = 2 if i >= 4 else i%2
                h.button(Int32(id),x+cell*Float32(col),bottom-148 if top else bottom-98,cell-4,44,
                         name,"",h.STYLE_TOOL,panel,paper,14)
                h.control_state(Int32(id),idle and writable and count == 2,False)
            h.button(COMPOUND,x,bottom-48,step-4,44,"Compound","",h.STYLE_TOOL,panel,paper,14)
            h.button(FLIP_FRONT,x+step,bottom-48,step-4,44,"Flip & combine","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(COMPOUND,idle and writable and count == 2,False)
            h.control_state(FLIP_FRONT,idle and writable and count == 2,False)
            h.button(BUILDER,x,bottom+2,step-4,44,"Shape Builder","",h.STYLE_TOOL,accent,chrome,14)
            h.control_state(BUILDER,idle and writable and count == 2,False)
            h.button(DONE,x+step,bottom+2,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(DONE,idle,False)
            return
        if self.key_mode:
            var y = bottom-98
            h.rect(x-8,y-6,width+16,108,12,chrome)
            h.button(LESS,x,y,44,44,"Less gap",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
            h.button(MORE,x+width-44,y,44,44,"More gap",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
            h.control_state(LESS,idle and self.gap > 0,False)
            h.control_state(MORE,idle and self.gap < MAX_GAP_UNITS,False)
            h.slider(SLIDER,x+50,y,width-100,44,"Object gap",Float32(self.gap)/Float32(MAX_GAP_UNITS),accent,panel)
        else:
            var y = bottom-98
            h.rect(x-8,y-6,width+16,108,12,chrome)
            var can_blend = count == 2 or count == 3
            var step = (width+4)/Float32(6 if can_blend else 5)
            h.button(LAYER,x+width-step+4,y,step-4,44,"Layer","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(LAYER,idle and writable and count <= MAX_ARRANGE
                            and len(studio.marks)+count <= MAX_DRAWING_MARKS,False)
            if can_blend:
                h.button(bp.SHOW,x+4*step,y,step-4,44,"Blend","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(bp.SHOW,idle and writable,False)
            for i in range(4):
                var id = BACK+i
                var name = String("Back" if id == BACK else "Front")
                if id == LOWER or id == RAISE:
                    name = "Lower" if id == LOWER else "Raise"
                h.button(Int32(id),x+step*Float32(i),y,step-4,44,name,"",h.STYLE_TOOL,panel,paper,14)
                h.control_state(Int32(id),idle and writable and count <= MAX_ARRANGE,False)
        for i in range(11):
            var step = (width+4)/Float32(6 if i < 6 else 5)
            var compact = step < 88
            var id = HORIZONTAL+i if i < 4 else (KEY if i == 4 else DONE+i-5)
            var active = False
            var enabled = idle
            var name = String("Done")
            if id == HORIZONTAL or id == VERTICAL:
                name = "Vertical" if id == VERTICAL else "Horizontal"
                if compact:
                    name = "X" if id == HORIZONTAL else "Y"
                active = (id == VERTICAL) == self.vertical
            elif id == SELECTION or id == PAGE:
                name = "Page" if id == PAGE else ("Set" if compact else "Selection")
                active = not self.key_mode and (id == PAGE) == self.page
            elif id == KEY:
                name = "Key" if compact else "Key object"
                enabled = enabled and 2 <= count <= MAX_ARRANGE
                active = self.key_mode
            elif id >= START:
                enabled = idle and writable and count <= MAX_ARRANGE
                if id == START:
                    name = "Top" if self.vertical else "Left"
                elif id == CENTER:
                    name = "Middle" if self.vertical else "Center"
                elif id == END:
                    name = "Bottom" if self.vertical else "Right"
                elif id == CENTERS:
                    name = "Centers" if compact else "Space centers"
                else:
                    name = "Gaps" if compact else "Equal gaps"
                if self.key_mode:
                    enabled = enabled and self.key >= 0 and id != CENTERS
                    if id == GAPS:
                        name = String("Gap ",self.gap) if not compact else String("↔ ",self.gap)
                else:
                    enabled = enabled and (count >= 3 if id >= CENTERS else (self.page or count >= 2))
            var highlight = active or id == DONE
            h.button(Int32(id),x+step*Float32(i if i < 6 else i-6),bottom+Float32(-46 if i < 6 else 8),step-4,44,
                     name,"",h.STYLE_TOOL,accent if highlight else panel,chrome if highlight else paper,14)
            h.control_state(Int32(id),enabled,active)
